(* cxu plugin core: third-party relay (中转站) provider
   connector. Data model copied from codex-react-ui
   (freehand branch) ProviderConfig / ChannelGroupConfig:
   one provider (service provider instance) carries many
   groups; each group has its own ratio, quota, priority,
   weight, key-rotation pool, response protocol, credential
   source, base-URL / endpoint-path overrides, model and
   status-code mappings, fallback, tiered context ratios,
   request limits, black/allow lists, etc.

   The store lives in ~/.config/opencode/cxu.json (0600,
   contains keys). [sync] materializes every enabled group
   as a custom provider entry (cxu-<provider>-<group>) in
   the opencode config, so the models are usable from
   /model like any other provider. Only cxu-* entries are
   touched; the rest of the config is preserved. *)

(* Null device spelling is platform-specific: opening
   "/dev/null" on native Windows fails (same caliber as
   lib/platform.ml devnull_path and swarm_common).  Cygwin
   keeps POSIX paths, so only Win32 maps to NUL. *)
let devnull_path_for os_type =
  if os_type = "Win32" then "NUL" else "/dev/null"

let devnull_path = devnull_path_for Sys.os_type

let config_dir () =
  (* Unified host/plugin resolution (lib/platform.ml
     Paths.config): OPENCODE_CONFIG_DIR, then
     $XDG_CONFIG_HOME/opencode, then on Win32
     %APPDATA%\opencode (roaming; USERPROFILE\AppData\Roaming
     when APPDATA is unset), then $HOME/.config/opencode,
     and with no home at all a cwd-relative
     .config/opencode instead of crashing. *)
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  match env "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match env "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None ->
          if Sys.os_type = "Win32" then
            match env "APPDATA" with
            | Some dir -> Filename.concat dir "opencode"
            | None -> (
                match env "USERPROFILE" with
                | Some home ->
                    Filename.concat
                      (Filename.concat
                         (Filename.concat home "AppData")
                         "Roaming")
                      "opencode"
                | None -> (
                    match env "HOME" with
                    | Some home ->
                        Filename.concat
                          (Filename.concat home ".config")
                          "opencode"
                    | None -> ".config/opencode"))
          else
            match env "HOME" with
            | Some home ->
                Filename.concat
                  (Filename.concat home ".config") "opencode"
            | None -> ".config/opencode")

let store_path () =
  match Sys.getenv_opt "CXU_STORE" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "cxu.json"

let opencode_config_path () =
  match Sys.getenv_opt "OPENCODE_CONFIG" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "opencode.json"

let mkdir_p dir =
  let rec go path =
    if path <> "" && path <> "/" && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

let read_file path =
  let ic = open_in_bin path in
  let buf = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buf ic 4096
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buf

(* System random source (gateway token, share salt/iv, tmp
   names); falls back to Random.self_init mixing only if
   /dev/urandom is absent (native Windows has no such path;
   OCaml seeds Random from the OS there).  This is the one
   random caliber for the whole cxu plugin: cxu_share_common
   reuses it instead of opening /dev/urandom itself. *)
let secure_random_bytes bytes =
  let buf = Bytes.create bytes in
  let filled =
    try
      let fd = Unix.openfile "/dev/urandom" [ Unix.O_RDONLY ] 0 in
      let rec fill offset =
        if offset < bytes then begin
          let got = Unix.read fd buf offset (bytes - offset) in
          if got = 0 then raise End_of_file;
          fill (offset + got)
        end
      in
      Fun.protect
        ~finally:(fun () -> Unix.close fd)
        (fun () -> fill 0);
      true
    with Unix.Unix_error _ | End_of_file -> false
  in
  if not filled then begin
    Random.self_init ();
    for i = 0 to bytes - 1 do
      Bytes.set buf i (Char.chr (Random.int 256))
    done
  end;
  Bytes.to_string buf

let secure_random_hex bytes =
  let raw = secure_random_bytes bytes in
  let hex = Buffer.create (bytes * 2) in
  String.iter
    (fun c -> Buffer.add_string hex (Printf.sprintf "%02x" (Char.code c)))
    raw;
  Buffer.contents hex

let write_file ~perm path text =
  mkdir_p (Filename.dirname path);
  (* random O_EXCL temp in the target directory: a fixed
     [path ^ ".tmp"] name is symlink-plantable and races
     concurrent writers (export/store/config all share this);
     Fun.protect removes the temp on every path *)
  let tmp, oc =
    Filename.open_temp_file ~mode:[ Open_wronly ]
      ~temp_dir:(Filename.dirname path) ".cxu-" ".tmp"
  in
  Fun.protect
    ~finally:(fun () ->
      (try close_out oc with Sys_error _ -> ());
      try Sys.remove tmp with Sys_error _ -> ())
    (fun () ->
      Unix.chmod tmp perm;
      output_string oc text;
      close_out oc;
      Unix.rename tmp path;
      try Unix.chmod path perm with Unix.Unix_error _ -> ())

(* ---- JSON field helpers ---- *)

let fields_of = function Json.Object fields -> fields | _ -> []
let get name json = List.assoc_opt name (fields_of json)

let get_string name json =
  match get name json with Some (Json.String s) -> Some s | _ -> None

let get_string_default name default json =
  Option.value (get_string name json) ~default

let num_int n = Json.Number (string_of_int n)

let num_float f =
  Json.Number
    (if f = floor f then string_of_int (int_of_float f)
     else Printf.sprintf "%g" f)

let get_float name json =
  match get name json with
  | Some (Json.Number text) -> float_of_string_opt text
  | _ -> None

let get_int name json =
  match get_float name json with
  | Some f -> Some (int_of_float f)
  | None -> None

let get_bool name json =
  match get name json with Some (Json.Bool b) -> Some b | _ -> None

let get_strings name json =
  match get name json with
  | Some (Json.Array items) ->
      List.filter_map
        (function Json.String s -> Some s | _ -> None)
        items
  | _ -> []

let set_field name value json =
  Json.Object
    ((name, value)
    :: List.filter (fun (key, _) -> key <> name) (fields_of json))

let remove_field name json =
  Json.Object
    (List.filter (fun (key, _) -> key <> name) (fields_of json))

let strings_json values =
  Json.Array (List.map (fun value -> Json.String value) values)

let slug text =
  let buf = Buffer.create (String.length text) in
  String.iter
    (fun c ->
      let c = Char.lowercase_ascii c in
      if
        (c >= 'a' && c <= 'z')
        || (c >= '0' && c <= '9')
        || c = '-' || c = '_'
      then Buffer.add_char buf c
      else if Buffer.length buf > 0 then Buffer.add_char buf '-')
    text;
  let slug = Buffer.contents buf in
  let slug =
    if slug <> "" && slug.[String.length slug - 1] = '-' then
      String.sub slug 0 (String.length slug - 1)
    else slug
  in
  let slug = if slug = "" then "provider" else slug in
  (* non-ASCII (e.g. Chinese) names slugify lossily and
     collide; suffix a stable hash of the original name *)
  let has_non_ascii =
    let rec go i =
      i < String.length text
      && (Char.code text.[i] >= 128 || go (i + 1))
    in
    go 0
  in
  if has_non_ascii then
    slug ^ "-"
    ^ String.sub (Digest.to_hex (Digest.string text)) 0 6
  else slug

let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.)

let mask_key key =
  let len = String.length key in
  if len <= 8 then "********"
  else
    String.sub key 0 4 ^ "..." ^ String.sub key (len - 4) 4

(* Polling cursors live in memory only (reference
   relayKeyCursors Map): persisting them rewrote the whole
   store on every request and lost concurrent updates. *)
let key_cursors : (string, int) Hashtbl.t = Hashtbl.create 16
let key_cursors_mutex = Mutex.create ()

let cursor_start cursor_key count ~advance =
  if count <= 0 then 0
  else begin
    Mutex.lock key_cursors_mutex;
    let current =
      Option.value (Hashtbl.find_opt key_cursors cursor_key)
        ~default:0
    in
    let start = ((current mod count) + count) mod count in
    if advance then
      Hashtbl.replace key_cursors cursor_key ((start + 1) mod count);
    Mutex.unlock key_cursors_mutex;
    start
  end

let random_index count =
  if count <= 1 then 0
  else
    let hex = secure_random_hex 4 in
    (int_of_string ("0x" ^ hex) land max_int) mod count

(* ---- store ---- *)

let empty_store =
  Json.Object
    [
      ("schema", Json.String "cxu.v1");
      ("providers", Json.Array []);
      ("cursors", Json.Object []);
    ]

let load_store () =
  let path = store_path () in
  if not (Sys.file_exists path) then empty_store
  else
    match Json.parse (read_file path) with
    | Ok json -> json
    | Error error ->
        failwith
          ("cxu store parse failed: " ^ Json.error_to_string error)

let save_store store =
  write_file ~perm:0o600 (store_path ())
    (Json.to_string_pretty store ^ "\n")

(* Cross-process store lock: gateway usage/auto-ban updates
   and every CLI/TUI-panel store mutation reload-modify-save
   under the same flock, so a concurrent gateway increment
   cannot be lost by a CLI save of a stale store (or the
   reverse), and no writer renames over a torn store.

   Re-entrant in-process: a locked CLI command may call
   [update_store]/[sync] helpers that take the lock again;
   POSIX fcntl locks are per-process, so a naive nested
   lockf would succeed and its unlock would drop the outer
   lock early. The owner/depth pair (guarded by the mutex
   for cross-thread exclusion, which flock alone does not
   give inside one process) makes nesting a no-op. *)
let store_lock_mutex = Mutex.create ()
let store_lock_owner = ref None
let store_lock_depth = ref 0

let with_store_lock f =
  let self = Thread.id (Thread.self ()) in
  if !store_lock_owner = Some self then begin
    incr store_lock_depth;
    Fun.protect ~finally:(fun () -> decr store_lock_depth) f
  end
  else begin
    (* Bounded wait: a wedged holder (stopped process, hung
       filesystem, a fetch that never returns) must not freeze
       every panel/CLI/gateway accounting call forever on
       flock/mutex. Legit holders finish within the fetch /
       catalog / gateway-start deadlines; past the bound the
       caller gets a clear error instead of a silent hang. *)
    let lock_deadline =
      Unix.gettimeofday ()
      +. (match Sys.getenv_opt "CXU_STORE_LOCK_TIMEOUT_SEC" with
          | Some text -> (
              match float_of_string_opt (String.trim text) with
              | Some seconds when seconds > 0.0 -> seconds
              | _ -> 60.0)
          | None -> 60.0)
    in
    let rec lock_mutex () =
      if Mutex.try_lock store_lock_mutex then ()
      else if Unix.gettimeofday () >= lock_deadline then
        failwith
          "cxu: store lock held by another cxu process for over \
           the CXU_STORE_LOCK_TIMEOUT_SEC bound; not waiting \
           forever (check for a wedged cxu process)"
      else begin
        Unix.sleepf 0.05;
        lock_mutex ()
      end
    in
    lock_mutex ();
    Fun.protect
      ~finally:(fun () ->
        store_lock_owner := None;
        store_lock_depth := 0;
        Mutex.unlock store_lock_mutex)
      (fun () ->
        store_lock_owner := Some self;
        store_lock_depth := 1;
        mkdir_p (Filename.dirname (store_path ()));
        let fd =
          Unix.openfile (store_path () ^ ".lock")
            [ Unix.O_WRONLY; Unix.O_CREAT ] 0o600
        in
        Fun.protect
          ~finally:(fun () ->
            (try Unix.lockf fd Unix.F_ULOCK 0
             with Unix.Unix_error _ -> ());
            Unix.close fd)
          (fun () ->
            let rec lock_file () =
              match
                try
                  Unix.lockf fd Unix.F_TLOCK 0;
                  `Locked
                with Unix.Unix_error (Unix.EACCES, _, _)
                   | Unix.Unix_error (Unix.EAGAIN, _, _) ->
                  `Busy
              with
              | `Locked -> ()
              | `Busy ->
                  if Unix.gettimeofday () >= lock_deadline then
                    failwith
                      "cxu: store lock held by another cxu \
                       process for over the \
                       CXU_STORE_LOCK_TIMEOUT_SEC bound; not \
                       waiting forever (check for a wedged cxu \
                       process)"
                  else begin
                    Unix.sleepf 0.05;
                    lock_file ()
                  end
            in
            lock_file ();
            f ()))
  end

let update_store f =
  with_store_lock (fun () ->
      let store = load_store () in
      match f store with
      | Some store -> save_store store
      | None -> ())

let providers_of store =
  match get "providers" store with
  | Some (Json.Array items) -> items
  | _ -> []

(* web soft-delete: trashedAt hides the relay from list and
   sync until restored or purged *)
let provider_trashed provider =
  match get "trashedAt" provider with
  | Some Json.Null | None -> false
  | Some _ -> true

let active_providers store =
  List.filter
    (fun provider -> not (provider_trashed provider))
    (providers_of store)

let with_providers store providers =
  set_field "providers" (Json.Array providers) store

let provider_id provider =
  get_string_default "id" "" provider

let find_provider store name =
  (* exact id first: catalog:/custom ids are not slugs, and
     slug(name) must never shadow a different exact id *)
  match
    List.find_opt
      (fun provider -> provider_id provider = name)
      (providers_of store)
  with
  | Some _ as found -> found
  | None ->
      let wanted = slug name in
      List.find_opt
        (fun provider ->
          provider_id provider = wanted
          || get_string_default "name" "" provider = name)
        (providers_of store)

let groups_of provider =
  match get "groups" provider with
  | Some (Json.Array items) -> items
  | _ -> []

let group_id group = get_string_default "id" "" group

let find_group provider name =
  match
    List.find_opt
      (fun group -> group_id group = name)
      (groups_of provider)
  with
  | Some _ as found -> found
  | None ->
      let wanted = slug name in
      List.find_opt
        (fun group ->
          group_id group = wanted
          || get_string_default "name" "" group = name)
        (groups_of provider)

let replace_provider store provider =
  with_providers store
    (List.map
       (fun item ->
         if provider_id item = provider_id provider then provider
         else item)
       (providers_of store))

let replace_group provider group =
  set_field "groups"
    (Json.Array
       (List.map
          (fun item ->
            if group_id item = group_id group then group else item)
          (groups_of provider)))
    provider

(* ---- defaults copied from the reference UI ---- *)

(* Web enum (RelayResponseProtocol) is the first four;
   mistral/cohere are opencode-native wire protocols
   (lib/provider_mistral.ml mistral-chat, provider_cohere.ml
   cohere-chat) added so a group can speak them through
   opencode's own provider implementation: sync maps the
   protocol to its @ai-sdk package and the gateway forwards
   same-protocol, no translation layer. Bedrock converse
   (SigV4) and Vertex (OAuth) have no key-relayable wire
   protocol; azure/xai ride responses/chat above. *)
let protocols =
  [ "openai-response"; "openai"; "anthropic"; "gemini";
    "mistral"; "cohere" ]

let normalize_protocol = function
  | "responses" | "openai-responses" | "openai_response" ->
      "openai-response"
  | "chat" | "openai-compatible" | "compatible" -> "openai"
  | "claude" -> "anthropic"
  | "google" -> "gemini"
  | "mistral-chat" -> "mistral"
  | "cohere-chat" -> "cohere"
  | other -> other

let group_protocol group =
  normalize_protocol
    (get_string_default "responseProtocol" "openai-response" group)

let default_group ~name ~protocol ~keys =
  Json.Object
    [
      ("id", Json.String (slug name));
      ("name", Json.String name);
      ("kind", Json.String "text");
      ( "capabilities",
        Json.Object
          [
            ("text", Json.Bool true);
            ("imageGeneration", Json.Bool false);
            ("imageEdits", Json.Bool false);
          ] );
      ("status", Json.String "enabled");
      ("groupRatio", num_float 1.0);
      ("quotaUsd", Json.Null);
      ("usedQuotaUsd", num_float 0.0);
      ("priority", num_int 1);
      ("weight", num_int 0);
      ("keyMode", Json.String "polling");
      ("models", Json.Array []);
      ("supportedEndpointTypes", Json.Array []);
      ("responseProtocol", Json.String protocol);
      ("responseProtocolMode", Json.String "fixed");
      ("claudeCodeHeadersEnabled", Json.Bool false);
      ("promptCacheRouting", Json.String "auto");
      ("authType", Json.String "inherit");
      ("credentialMode", Json.String "group");
      ("catalogManaged", Json.Bool false);
      ("modelMapping", Json.Array []);
      ("advancedModelMapping", Json.Array []);
      ("statusCodeMapping", Json.Array []);
      ("autoBan", Json.Bool true);
      ("contextWindow", num_int 0);
      ("commandBlacklistEnabled", Json.Bool true);
      ("commandBlacklist", Json.Array []);
      ("networkAllowlist", Json.Array []);
      ("keys", strings_json keys);
      ("enableFallback", Json.Bool false);
      ("enableTieredContext", Json.Bool false);
      ("tieredContextRatios", Json.Array []);
    ]

let default_provider ~name ~provider_name ~base_url ~api_key
    ~protocol =
  let now = now_ms () in
  Json.Object
    [
      ("id", Json.String (slug name));
      ("kind", Json.String "responsesRelay");
      ("name", Json.String name);
      ( "serviceProvider",
        Json.Object
          [
            ("id", Json.String (slug provider_name));
            ("name", Json.String provider_name);
          ] );
      ("baseUrl", Json.String base_url);
      ("apiKey", Json.String api_key);
      ("nativeModels", Json.Array []);
      ("modelAliases", Json.Array []);
      ("channelMode", Json.String "advanced");
      ( "groups",
        Json.Array
          [
            default_group ~name:"default" ~protocol
              ~keys:(if api_key = "" then [] else [ api_key ]);
          ] );
      ("quotaUsd", Json.Null);
      ("usedQuotaUsd", num_float 0.0);
      ("streamMaxRetries", num_int 5);
      ("stationType", Json.String "third_party");
      ("enableCheckin", Json.Bool true);
      ("remindCheckin", Json.Bool true);
      ("createdAt", num_int now);
      ("updatedAt", num_int now);
    ]

(* ---- field assignment (key=value) ---- *)

let group_numeric_fields =
  [
    "groupRatio";
    "quotaUsd";
    "priority";
    "weight";
    "requestLimit";
    "requestIntervalSeconds";
    "contextWindow";
  ]

let group_bool_fields =
  [
    "claudeCodeHeadersEnabled";
    "catalogManaged";
    "autoBan";
    "commandBlacklistEnabled";
    "enableFallback";
    "enableTieredContext";
  ]

let group_list_fields =
  [
    "models";
    "fetchedModels";
    "supportedEndpointTypes";
    "commandBlacklist";
    "networkAllowlist";
    "keys";
  ]

let group_string_fields =
  [
    "name";
    "baseUrl";
    "kind";
    "status";
    "keyMode";
    "responseProtocol";
    "responseProtocolMode";
    "claudeCodeVersion";
    "promptCacheRouting";
    "endpointPathOverride";
    "authType";
    "credentialMode";
    "catalogGroupName";
    "tag";
    "remark";
    "fallbackChannelId";
    "fallbackGroupName";
  ]

let provider_numeric_fields = [ "quotaUsd"; "streamMaxRetries" ]

let provider_bool_fields = [ "enableCheckin"; "remindCheckin" ]
let provider_list_fields = []

let provider_string_fields =
  [
    "name";
    "kind";
    "baseUrl";
    "apiKey";
    "channelMode";
    "stationType";
    "remark";
    "capabilityCatalogUrl";
  ]

(* Accept the screenshot's labels / snake_case as aliases. *)
let field_alias = function
  | "ratio" | "group_ratio" -> "groupRatio"
  | "quota" | "quota_usd" -> "quotaUsd"
  | "used_quota" -> "usedQuotaUsd"
  | "context" | "context_window" -> "contextWindow"
  | "protocol" | "response_protocol" -> "responseProtocol"
  | "protocol_mode" | "response_protocol_mode" ->
      "responseProtocolMode"
  | "credential" | "credential_mode" | "credential_source" ->
      "credentialMode"
  | "auth" | "auth_type" | "upstream_authentication" -> "authType"
  | "base_url" | "group_base_url" -> "baseUrl"
  | "endpoint" | "endpoint_path" | "endpoint_path_override" ->
      "endpointPathOverride"
  | "key_mode" -> "keyMode"
  | "request_limit" -> "requestLimit"
  | "request_interval" | "request_interval_seconds" ->
      "requestIntervalSeconds"
  | "fallback" -> "enableFallback"
  | "tiered_context" -> "enableTieredContext"
  | "station_type" -> "stationType"
  | "channel_mode" -> "channelMode"
  | "api_key" -> "apiKey"
  | "default_model" -> "defaultModel"
  | other -> other

let split_csv text =
  String.split_on_char ',' text
  |> List.map String.trim
  |> List.filter (fun item -> item <> "")

let assign ~numeric ~bools ~lists ~strings json assignment =
  match String.index_opt assignment '=' with
  | None -> Error ("expected key=value, got: " ^ assignment)
  | Some index ->
      let key =
        field_alias
          (String.trim (String.sub assignment 0 index))
      in
      let value =
        String.sub assignment (index + 1)
          (String.length assignment - index - 1)
      in
      if List.mem key numeric then
        if value = "" || value = "null" || value = "unlimited"
        then Ok (set_field key Json.Null json)
        else
          match float_of_string_opt value with
          | Some number when number < 0.0 && key <> "quotaUsd" ->
              Error (key ^ ": must be >= 0")
          | Some number
            when (key = "priority" || key = "weight"
                  || key = "requestLimit" || key = "contextWindow"
                  || key = "streamMaxRetries")
                 && number <> Float.floor number ->
              Error (key ^ ": must be an integer")
          | Some number when key = "streamMaxRetries" ->
              (* clampRetryCount: 5..100 *)
              Ok
                (set_field key
                   (num_int
                      (max 5 (min 100 (int_of_float number))))
                   json)
          | Some number
            when key = "contextWindow" && number < 1024.0 ->
              (* web save: contextWindow < 1024 is dropped *)
              Ok (remove_field key json)
          | Some number ->
              Ok (set_field key (num_float number) json)
          | None -> Error (key ^ ": not a number: " ^ value)
      else if List.mem key bools then
        match String.lowercase_ascii (String.trim value) with
        | "true" | "yes" | "on" | "1" ->
            Ok (set_field key (Json.Bool true) json)
        | "false" | "no" | "off" | "0" ->
            Ok (set_field key (Json.Bool false) json)
        | _ -> Error (key ^ ": not a boolean: " ^ value)
      else if List.mem key lists then
        if
          key = "keys"
          && List.exists
               (fun item ->
                 let len = String.length item in
                 len >= 7
                 && String.sub item 4 3 = "...")
               (split_csv value)
        then
          Error "keys: masked key text cannot be saved as a key"
        else
          Ok
            (set_field key
               (strings_json
                  (if key = "keys" then
                     (List.fold_left
                        (fun acc item ->
                          if List.mem item acc then acc
                          else acc @ [ item ])
                        [] (split_csv value))
                   else split_csv value))
               json)
      else if List.mem key strings then
        let value =
          if key = "responseProtocol" then
            normalize_protocol value
          else value
        in
        if
          key = "apiKey" && String.length value >= 7
          && String.sub value 4 3 = "..."
        then Error "apiKey: masked key text cannot be saved"
        else if
          key = "baseUrl" && value <> ""
          && not
               (String.length value > 7
                && (String.sub value 0 7 = "http://"
                    || (String.length value > 8
                        && String.sub value 0 8 = "https://")))
        then Error "baseUrl: must start with http:// or https://"
        else if
          key = "capabilityCatalogUrl" && value <> ""
          && not
               (String.length value > 7
                && (String.sub value 0 7 = "http://"
                    || (String.length value > 8
                        && String.sub value 0 8 = "https://")))
        then
          Error
            "capabilityCatalogUrl: must start with http:// or              https://"
        else if key = "name" && String.trim value = "" then
          Error "name: must not be empty"
        else if
          (* enum whitelists (shared types) *)
          let allowed =
            match key with
            | "responseProtocol" ->
                Some
                  [ "openai-response"; "openai"; "anthropic";
                    "gemini"; "mistral"; "cohere" ]
            | "responseProtocolMode" ->
                Some [ "fixed"; "model_auto" ]
            | "authType" ->
                Some
                  [ "none"; "inherit"; "bearer"; "anthropic";
                    "google_api_key"; "google_query_key" ]
            | "credentialMode" -> Some [ "group"; "provider" ]
            | "keyMode" ->
                Some [ "single"; "random"; "polling" ]
            | "status" -> Some [ "enabled"; "disabled" ]
            | "kind" ->
                Some
                  [ "text"; "image"; "responsesRelay"; "openai";
                    "anthropic"; "gemini"; "ollama"; "lmstudio" ]
            | "promptCacheRouting" ->
                Some [ "auto"; "enabled"; "disabled" ]
            | "stationType" ->
                Some
                  [ "third_party"; "rich"; "charity"; "official" ]
            | "channelMode" -> Some [ "fast"; "advanced" ]
            | _ -> None
          in
          match allowed with
          | Some allowed ->
              value <> "" && not (List.mem value allowed)
          | None -> false
        then
          Error
            (key ^ ": invalid value " ^ value
             ^ " (not in enum whitelist)")
        else
          Ok
            (if value = "" then remove_field key json
             else set_field key (Json.String value) json)
      else Error ("unknown field: " ^ key)

(* Mapping text (web format): entries split by comma/newline,
   [from=to] / [fromCode=toCode]. The legacy colon form is
   still read ([from:to]) but a model name containing a colon
   (llama3.1:8b) must use [=]; malformed entries are an
   error, never silently dropped. *)
let mapping_entries value =
  value
  |> String.map (fun c -> if c = '\n' || c = '\r' then ',' else c)
  |> split_csv

let parse_model_mapping_text value =
  List.fold_left
    (fun acc entry ->
      match acc with
      | Error _ -> acc
      | Ok pairs -> (
          let split_at index =
            ( String.trim (String.sub entry 0 index),
              String.trim
                (String.sub entry (index + 1)
                   (String.length entry - index - 1)) )
          in
          match String.index_opt entry '=' with
          | Some index ->
              let from_, to_ = split_at index in
              if from_ = "" || to_ = "" || String.contains to_ '='
              then
                Error
                  ("modelMapping: expected from=to, got: " ^ entry)
              else Ok (pairs @ [ (from_, to_) ])
          | None -> (
              match String.split_on_char ':' entry with
              | [ from_; to_ ]
                when String.trim from_ <> ""
                     && String.trim to_ <> "" ->
                  Ok
                    (pairs
                    @ [ (String.trim from_, String.trim to_) ])
              | _ ->
                  Error
                    ("modelMapping: expected from=to (use = when                      a model name contains ':'), got: "
                    ^ entry))))
    (Ok []) (mapping_entries value)

let parse_status_mapping_text value =
  List.fold_left
    (fun acc entry ->
      match acc with
      | Error _ -> acc
      | Ok pairs -> (
          let parts =
            match String.index_opt entry '=' with
            | Some index ->
                Some
                  ( String.trim (String.sub entry 0 index),
                    String.trim
                      (String.sub entry (index + 1)
                         (String.length entry - index - 1)) )
            | None -> (
                match String.split_on_char ':' entry with
                | [ from_; to_ ] ->
                    Some (String.trim from_, String.trim to_)
                | _ -> None)
          in
          match parts with
          | Some (from_, to_) -> (
              match
                (int_of_string_opt from_, int_of_string_opt to_)
              with
              | Some from_, Some to_
                when from_ >= 200 && from_ <= 599 && to_ >= 200
                     && to_ <= 599 ->
                  Ok (pairs @ [ (from_, to_) ])
              | _ ->
                  Error
                    ("statusCodeMapping: codes must be integers                      200-599, got: "
                    ^ entry))
          | None ->
              Error
                ("statusCodeMapping: expected from=to, got: "
                ^ entry)))
    (Ok []) (mapping_entries value)

let model_mapping_json pairs =
  Json.Array
    (List.map
       (fun (from_, to_) ->
         Json.Object
           [
             ("from", Json.String from_);
             ("to", Json.String to_);
           ])
       pairs)

let status_mapping_json pairs =
  Json.Array
    (List.map
       (fun (from_, to_) ->
         Json.Object
           [ ("from", num_int from_); ("to", num_int to_) ])
       pairs)

(* advanced mapping text: req>provider/group:model or
   req>model; the target model may itself contain ':'.
   Existing rules keep their enabled flag (a disabled rule
   must not silently re-enable on panel save). *)
let parse_advanced_mapping_text ?(existing = []) value =
  List.fold_left
    (fun acc entry ->
      match acc with
      | Error _ -> acc
      | Ok rules -> (
          match String.split_on_char '>' entry with
          | [ request; target ]
            when String.trim request <> ""
                 && String.trim target <> "" ->
              let request = String.trim request in
              let target = String.trim target in
              let enabled =
                match
                  List.find_opt
                    (fun rule ->
                      get_string "requestModel" rule
                      = Some request)
                    existing
                with
                | Some rule ->
                    get_bool "enabled" rule <> Some false
                | None -> true
              in
              let base =
                [
                  ("requestModel", Json.String request);
                  ("enabled", Json.Bool enabled);
                ]
              in
              let rule =
                match String.index_opt target '/' with
                | Some slash -> (
                    let where =
                      String.sub target 0 slash
                    in
                    let rest =
                      String.sub target (slash + 1)
                        (String.length target - slash - 1)
                    in
                    match String.index_opt rest ':' with
                    | Some colon
                      when String.trim where <> ""
                           && colon > 0 ->
                        let group_name =
                          String.trim
                            (String.sub rest 0 colon)
                        in
                        let target_model =
                          String.trim
                            (String.sub rest (colon + 1)
                               (String.length rest - colon - 1))
                        in
                        if group_name = "" || target_model = ""
                        then None
                        else
                          Some
                            (Json.Object
                               (base
                               @ [
                                   ( "targetProviderId",
                                     Json.String
                                       (String.trim where) );
                                   ( "targetGroupId",
                                     Json.String group_name );
                                   ( "targetModel",
                                     Json.String target_model );
                                 ]))
                    | _ -> None)
                | None ->
                    Some
                      (Json.Object
                         (base
                         @ [
                             ("targetModel", Json.String target);
                           ]))
              in
              (match rule with
               | Some rule -> Ok (rules @ [ rule ])
               | None ->
                   Error
                     ("advancedModelMapping: expected                       req>provider/group:model or req>model,                       got: "
                     ^ entry))
          | _ ->
              Error
                ("advancedModelMapping: expected                  req>provider/group:model or req>model, got: "
                ^ entry)))
    (Ok []) (mapping_entries value)


(* modelRates=model:input/cached/cacheWrite/output[/multiplier]
   entries separated by ';' (tokenPricing.ts rates) *)
let parse_model_rates value =
  if String.trim value = "" then Ok (Json.Array [])
  else
    let entries = String.split_on_char ';' value in
    let parsed =
      List.map
        (fun entry ->
          match String.split_on_char ':' (String.trim entry) with
          | [ model; rates ] -> (
              let numbers =
                String.split_on_char '/' rates
                |> List.map (fun part ->
                       float_of_string_opt (String.trim part))
              in
              match numbers with
              | [ Some input; Some cached; Some write; Some output ]
                ->
                  Ok
                    (Json.Object
                       [
                         ("model", Json.String (String.trim model));
                         ("inputUsdPerMillion", num_float input);
                         ( "cachedInputUsdPerMillion",
                           num_float cached );
                         ("cacheWriteUsdPerMillion", num_float write);
                         ("outputUsdPerMillion", num_float output);
                       ])
              | [ Some input; Some cached; Some write; Some output;
                  Some multiplier ] ->
                  Ok
                    (Json.Object
                       [
                         ("model", Json.String (String.trim model));
                         ("inputUsdPerMillion", num_float input);
                         ( "cachedInputUsdPerMillion",
                           num_float cached );
                         ("cacheWriteUsdPerMillion", num_float write);
                         ("outputUsdPerMillion", num_float output);
                         ("multiplier", num_float multiplier);
                       ])
              | _ -> Error entry)
          | _ -> Error entry)
        entries
    in
    match
      List.find_map
        (function Error entry -> Some entry | Ok _ -> None)
        parsed
    with
    | Some entry ->
        Error
          ("modelRates: invalid entry " ^ entry
           ^ " (expected               model:input/cached/cacheWrite/output[/multiplier])")
    | None ->
        Ok
          (Json.Array
             (List.filter_map
                (function Ok rate -> Some rate | Error _ -> None)
                parsed))

let assign_group group assignment =
  match String.index_opt assignment '=' with
  | None ->
      Error ("expected key=value, got: " ^ assignment)
  | Some index ->
      let key =
        field_alias
          (String.trim (String.sub assignment 0 index))
      in
      let value =
        String.sub assignment (index + 1)
          (String.length assignment - index - 1)
      in
      let bool_value =
        match String.lowercase_ascii (String.trim value) with
        | "true" | "yes" | "on" | "1" -> Some true
        | "false" | "no" | "off" | "0" -> Some false
        | _ -> None
      in
      if String.contains key '.' then
        (* nested: capabilities.text=true, image.defaultModel=x *)
        match String.split_on_char '.' key with
        | [ parent; child ]
          when parent = "capabilities" || parent = "image" ->
            let nested =
              match get parent group with
              | Some (Json.Object _ as json) -> json
              | _ -> Json.Object []
            in
            let child_value =
              match bool_value with
              | Some b -> Json.Bool b
              | None -> Json.String value
            in
            Ok
              (set_field parent
                 (set_field child child_value nested)
                 group)
        | _ -> Error ("unknown nested field: " ^ key)
      else if
        key = "keys" && split_csv value = []
        && get_string_default "authType" "inherit" group <> "none"
      then
        Error
          "keys: a key is required (set authType=none for a            keyless group)"
      else if key = "modelRates" then
        Result.map (fun rates -> set_field key rates group)
          (parse_model_rates value)
      else if key = "modelMapping" then
        Result.map
          (fun pairs ->
            set_field key (model_mapping_json pairs) group)
          (parse_model_mapping_text value)
      else if key = "statusCodeMapping" then
        Result.map
          (fun pairs ->
            set_field key (status_mapping_json pairs) group)
          (parse_status_mapping_text value)
      else if key = "advancedModelMapping" then
        let existing =
          match get "advancedModelMapping" group with
          | Some (Json.Array rules) -> rules
          | _ -> []
        in
        Result.map
          (fun rules -> set_field key (Json.Array rules) group)
          (parse_advanced_mapping_text ~existing value)
      else if key = "tieredContextRatios" then
        (* min-max=ratio,... (legacy min-max:ratio read too);
           max empty = infinity; malformed = error *)
        List.fold_left
          (fun acc tier ->
            match acc with
            | Error _ -> acc
            | Ok tiers -> (
                let range, ratio =
                  match String.index_opt tier '=' with
                  | Some index ->
                      ( String.sub tier 0 index,
                        String.sub tier (index + 1)
                          (String.length tier - index - 1) )
                  | None -> (
                      match String.rindex_opt tier ':' with
                      | Some index ->
                          ( String.sub tier 0 index,
                            String.sub tier (index + 1)
                              (String.length tier - index - 1)
                          )
                      | None -> (tier, ""))
                in
                match String.split_on_char '-' (String.trim range) with
                | [ min_tokens; max_tokens ] -> (
                    match
                      ( int_of_string_opt (String.trim min_tokens),
                        float_of_string_opt (String.trim ratio) )
                    with
                    | Some min_tokens, Some ratio
                      when min_tokens >= 0 && ratio >= 0.0 ->
                        let max_tokens =
                          String.trim max_tokens
                        in
                        if
                          max_tokens <> ""
                          && int_of_string_opt max_tokens = None
                        then
                          Error
                            ("tieredContextRatios: bad maxTokens                              in: "
                            ^ tier)
                        else
                          Ok
                            (tiers
                            @ [
                                Json.Object
                                  [
                                    ( "minTokens",
                                      num_int min_tokens );
                                    ( "maxTokens",
                                      match
                                        int_of_string_opt
                                          max_tokens
                                      with
                                      | Some max_tokens ->
                                          num_int max_tokens
                                      | None -> Json.Null );
                                    ("ratio", num_float ratio);
                                  ];
                              ])
                    | _ ->
                        Error
                          ("tieredContextRatios: expected                            min-max=ratio, got: "
                          ^ tier))
                | _ ->
                    Error
                      ("tieredContextRatios: expected                        min-max=ratio, got: "
                      ^ tier)))
          (Ok []) (mapping_entries value)
        |> Result.map (fun tiers ->
               set_field key (Json.Array tiers) group)
      else
        assign ~numeric:group_numeric_fields
          ~bools:group_bool_fields ~lists:group_list_fields
          ~strings:group_string_fields group assignment

let assign_provider provider assignment =
  match String.index_opt assignment '=' with
  | Some index
    when field_alias
           (String.trim (String.sub assignment 0 index))
         = "modelRates" ->
      let value =
        String.sub assignment (index + 1)
          (String.length assignment - index - 1)
      in
      Result.map
        (fun rates -> set_field "modelRates" rates provider)
        (parse_model_rates value)
  | _ ->
      assign ~numeric:provider_numeric_fields
        ~bools:provider_bool_fields ~lists:provider_list_fields
        ~strings:provider_string_fields provider assignment

let assign_all assign_one json assignments =
  List.fold_left
    (fun acc assignment ->
      match acc with
      | Error _ -> acc
      | Ok json -> assign_one json assignment)
    (Ok json) assignments

(* ---- upstream model fetch ---- *)

let strip_trailing_slash text =
  let len = String.length text in
  if len > 0 && text.[len - 1] = '/' then
    String.sub text 0 (len - 1)
  else text

let group_base_url provider group =
  match get_string "baseUrl" group with
  | Some url when url <> "" -> strip_trailing_slash url
  | _ ->
      strip_trailing_slash
        (get_string_default "baseUrl" "" provider)

let group_enabled group =
  get_string_default "status" "enabled" group = "enabled"

(* image groups (kind=image, or text capability off while an
   image capability is on) never serve text chat: sync and
   the gateway must not offer them as chat providers *)
let group_is_image group =
  get_string_default "kind" "text" group = "image"
  ||
  match get "capabilities" group with
  | Some caps ->
      get_bool "text" caps = Some false
      && (get_bool "imageGeneration" caps = Some true
          || get_bool "imageEdits" caps = Some true)
  | None -> false

let replace_all text needle replacement =
  let nlen = String.length needle in
  if nlen = 0 then text
  else
    let buf = Buffer.create (String.length text) in
    let rec go i =
      if i + nlen <= String.length text
         && String.sub text i nlen = needle
      then begin
        Buffer.add_string buf replacement;
        go (i + nlen)
      end
      else if i < String.length text then begin
        Buffer.add_char buf text.[i];
        go (i + 1)
      end
    in
    go 0;
    Buffer.contents buf

(* encodeURIComponent, as the reference expands {model} *)
let uri_encode_component text =
  let buf = Buffer.create (String.length text) in
  String.iter
    (fun c ->
      if
        (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || List.mem c [ '-'; '_'; '.'; '!'; '~'; '*'; '\''; '('; ')' ]
      then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c)))
    text;
  Buffer.contents buf

let expand_endpoint_template template model =
  replace_all template "{model}" (uri_encode_component model)

(* joinRelayEndpoint (relayProtocolGateway.ts): override /
   catalog path is a complete path template replacing the
   default endpoint path, never appended after it; a base
   already ending /v1 (or /v1beta) is not duplicated *)
let join_relay_endpoint base path =
  let base = strip_trailing_slash (String.trim base) in
  let suffix = String.trim path in
  if
    String.length suffix >= 7
    && (String.sub suffix 0 7 = "http://"
        || (String.length suffix >= 8
            && String.sub suffix 0 8 = "https://"))
  then suffix
  else
    let suffix =
      if suffix = "" || suffix.[0] = '/' then suffix
      else "/" ^ suffix
    in
    let ends suffix_of_base =
      Filename.check_suffix base suffix_of_base
    in
    let starts prefix =
      String.length suffix >= String.length prefix
      && String.sub suffix 0 (String.length prefix) = prefix
    in
    if ends "/v1" && starts "/v1beta/" then
      String.sub base 0 (String.length base - 3) ^ suffix
    else if ends "/v1" && starts "/v1/" then
      base ^ String.sub suffix 3 (String.length suffix - 3)
    else if ends "/v1beta" && starts "/v1beta/" then
      base ^ String.sub suffix 7 (String.length suffix - 7)
    else base ^ suffix

let dedup_strings values =
  List.fold_left
    (fun acc value ->
      let value = String.trim value in
      if value = "" || List.mem value acc then acc
      else acc @ [ value ])
    [] values

(* parseQuickManualModelsText: comma / fullwidth comma /
   enumeration comma / whitespace separated, deduped *)
let parse_manual_models text =
  let buf = Buffer.create (String.length text) in
  let rec go i =
    if i < String.length text then begin
      let c = text.[i] in
      if c = ',' || c = ' ' || c = '\t' || c = '\n' || c = '\r'
      then begin
        Buffer.add_char buf ',';
        go (i + 1)
      end
      else if
        (* U+FF0C fullwidth comma / U+3001 enumeration comma *)
        i + 2 < String.length text
        && Char.code c = 0xEF
        && Char.code text.[i + 1] = 0xBC
        && Char.code text.[i + 2] = 0x8C
      then begin
        Buffer.add_char buf ',';
        go (i + 3)
      end
      else if
        i + 2 < String.length text
        && Char.code c = 0xE3
        && Char.code text.[i + 1] = 0x80
        && Char.code text.[i + 2] = 0x81
      then begin
        Buffer.add_char buf ',';
        go (i + 3)
      end
      else begin
        Buffer.add_char buf c;
        go (i + 1)
      end
    end
  in
  go 0;
  dedup_strings (split_csv (Buffer.contents buf))

(* isLikelyImageModel / filterModelsForGroup (web) *)
let is_likely_image_model model =
  let lower = String.lowercase_ascii (String.trim model) in
  let word_bounded needle =
    let n = String.length needle and h = String.length lower in
    let is_word c =
      (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '_'
    in
    let rec go i =
      i + n <= h
      && ((String.sub lower i n = needle
           && (i = 0 || not (is_word lower.[i - 1]))
           && (i + n = h || not (is_word lower.[i + n])))
          || go (i + 1))
    in
    go 0
  in
  List.exists word_bounded
    [
      "image"; "img"; "nano-banana"; "nano_banana"; "flux";
      "midjourney"; "mj"; "dall-e"; "dall_e"; "stable-diffusion";
      "stable_diffusion"; "sdxl"; "hidream"; "ideogram";
      "recraft"; "imagen"; "seedream"; "kolors"; "kling";
      "jimeng";
    ]
  || List.mem lower
       [
         "gpt-image-2-1k"; "gpt-image-2-2k"; "gpt-image-2-4k";
         "gpt-image-2-async"; "gemini-3-pro-image-preview";
         "gemini-3.1-flash-image-preview"; "nano_banana_2";
         "nano_banana_pro";
       ]

let filter_models_for_kind kind models =
  let wants_image = kind = "image" in
  dedup_strings models
  |> List.filter (fun model ->
         is_likely_image_model model = wants_image)

(* fetched-models toggle (axonhub semantics): selected
   already-in-group models are removed, selected new models
   are added, unselected current models are kept *)
let toggle_fetched_models ~kind ~current ~selected =
  let current = filter_models_for_kind kind current in
  let selected = filter_models_for_kind kind selected in
  let kept =
    List.filter (fun model -> not (List.mem model selected)) current
  in
  let added =
    List.filter (fun model -> not (List.mem model current)) selected
  in
  filter_models_for_kind kind (kept @ added)

(* curl config-file escaping: backslash first, then quote;
   CR/LF can never appear inside a quoted config value *)
let curl_config_escape text =
  let buf = Buffer.create (String.length text + 8) in
  String.iter
    (fun c ->
      match c with
      | '\\' -> Buffer.add_string buf "\\\\"
      | '"' -> Buffer.add_string buf "\\\""
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | c -> Buffer.add_char buf c)
    text;
  Buffer.contents buf

(* /v<digits> as a whole path segment (v2.example.com and
   /v2beta do not count as versioned) *)
let has_version_segment text =
  let lower = String.lowercase_ascii text in
  let len = String.length lower in
  let rec go i =
    if i + 2 >= len then false
    else if
      lower.[i] = '/' && lower.[i + 1] = 'v'
      && lower.[i + 2] >= '0' && lower.[i + 2] <= '9'
    then
      let rec digits j =
        if j < len && lower.[j] >= '0' && lower.[j] <= '9' then
          digits (j + 1)
        else j
      in
      let stop = digits (i + 2) in
      stop = len || lower.[stop] = '/' || go (i + 1)
    else go (i + 1)
  in
  go 0

let url_decode_segment text =
  let buf = Buffer.create (String.length text) in
  let hex c =
    if c >= '0' && c <= '9' then Char.code c - Char.code '0'
    else if c >= 'a' && c <= 'f' then Char.code c - Char.code 'a' + 10
    else if c >= 'A' && c <= 'F' then Char.code c - Char.code 'A' + 10
    else -1
  in
  let rec go i =
    if i < String.length text then begin
      if
        text.[i] = '%' && i + 2 < String.length text
        && hex text.[i + 1] >= 0 && hex text.[i + 2] >= 0
      then begin
        Buffer.add_char buf
          (Char.chr (hex text.[i + 1] * 16 + hex text.[i + 2]));
        go (i + 3)
      end
      else begin
        Buffer.add_char buf text.[i];
        go (i + 1)
      end
    end
  in
  go 0;
  Buffer.contents buf

let group_keys provider group =
  let keys = dedup_strings (get_strings "keys" group) in
  match get_string_default "credentialMode" "group" group with
  | "provider" ->
      let key = String.trim (get_string_default "apiKey" "" provider) in
      if key = "" then keys else [ key ]
  | _ ->
      if keys <> [] then keys
      else
        let key =
          String.trim (get_string_default "apiKey" "" provider)
        in
        if key = "" then [] else [ key ]

(* isFreeChannelGroup: keyless is legitimate for free groups
   and authType=none only *)
let is_free_group provider group =
  let base = group_base_url provider group in
  get_string_default "authType" "inherit" group = "none"
  || List.mem (group_id group)
       [ "opencode-free"; "opencode"; "cline-free"; "kilocode";
         "d2api"; "freebuff" ]
  || provider_id provider = "freebuff"
  || List.exists
       (fun needle ->
         let n = String.length needle in
         let rec go i =
           i + n <= String.length base
           && (String.sub base i n = needle || go (i + 1))
         in
         go 0)
       
       [ "opencode.ai"; "kilo.ai"; "cline.bot"; "freebuff";
         "codebuff.com" ]
  || provider_id provider = "opencode-free"

(* ---- local cline / freebuff tokens ----
   Reference resolveLocalClineToken /
   resolveLocalFreebuffCredentials: a keyless cline-free or
   freebuff group borrows the token the official client
   already stored on this machine. Without one the gateway
   must say so explicitly instead of forwarding keyless and
   surfacing a bare upstream 401. *)
let contains_sub haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let is_cline_group provider group =
  group_id group = "cline-free"
  || contains_sub (group_base_url provider group) "api.cline.bot"

let is_freebuff_group provider group =
  group_id group = "freebuff" || provider_id provider = "freebuff"
  || contains_sub (group_base_url provider group) "codebuff.com"

let home_path parts =
  List.fold_left Filename.concat (Sys.getenv "HOME") parts

let read_json_file path =
  if not (Sys.file_exists path) then None
  else
    match Json.parse (read_file path) with
    | Ok json -> Some json
    | Error _ -> None

let format_cline_token token =
  let token = String.trim token in
  if token = "" then ""
  else if
    String.length token >= 7 && String.sub token 0 7 = "workos:"
  then token
  else "workos:" ^ token

let cline_token_cache : (string * float) option ref = ref None

let local_cline_token () =
  match Sys.getenv_opt "CLINE_API_KEY" with
  | Some token when String.trim token <> "" ->
      Some (format_cline_token token)
  | _ -> (
      let now = Unix.gettimeofday () *. 1000.0 in
      match !cline_token_cache with
      | Some (token, expires_at) when expires_at -. now > 300000.0 ->
          Some token
      | _ -> (
          let path =
            match Sys.getenv_opt "CLINE_SETTINGS_PATH" with
            | Some path when String.trim path <> "" ->
                String.trim path
            | _ ->
                home_path
                  [ ".cline"; "data"; "settings"; "providers.json" ]
          in
          match read_json_file path with
          | None -> Option.map fst !cline_token_cache
          | Some json -> (
              let auth =
                match get "providers" json with
                | Some providers -> (
                    match get "cline" providers with
                    | Some cline -> (
                        match get "settings" cline with
                        | Some settings -> get "auth" settings
                        | None -> None)
                    | None -> None)
                | None -> None
              in
              match auth with
              | None -> Option.map fst !cline_token_cache
              | Some auth ->
                  let access =
                    String.trim
                      (get_string_default "accessToken" "" auth)
                  in
                  let refresh =
                    String.trim
                      (get_string_default "refreshToken" "" auth)
                  in
                  let expires_at =
                    Option.value (get_float "expiresAt" auth)
                      ~default:0.0
                  in
                  if
                    refresh <> ""
                    && expires_at > 0.0
                    && expires_at -. now < 300000.0
                  then begin
                    (* refresh via curl config on stdin; the
                       refreshed token is cached in memory
                       only, the cline settings file is not
                       rewritten *)
                    let body =
                      Json.to_string
                        (Json.Object
                           [
                             ("refreshToken", Json.String refresh);
                             ( "grantType",
                               Json.String "refresh_token" );
                           ])
                    in
                    let result =
                      try
                        let config_path, config_oc =
                          Filename.open_temp_file
                            ~mode:[ Open_wronly ] "cxu-curl" ".conf"
                        in
                        Unix.chmod config_path 0o600;
                        output_string config_oc
                          "header = \"Content-Type: application/json\"\n";
                        output_string config_oc
                          "header = \"User-Agent: Cline/4.1.16\"\n";
                        output_string config_oc
                          "header = \"X-CLIENT-TYPE: vscode\"\n";
                        output_string config_oc
                          "header = \"X-CLIENT-VERSION: 4.1.16\"\n";
                        output_string config_oc
                          "header = \"X-CORE-VERSION: 4.1.16\"\n";
                        output_string config_oc
                          "url = \"https://api.cline.bot/api/v1/auth/refresh\"\n";
                        close_out config_oc;
                        let ic, oc, ec =
                          Unix.open_process_args_full "curl"
                            [|
                              "curl"; "-s"; "-m"; "10"; "-K";
                              config_path; "--data-binary"; "@-";
                            |]
                            (Unix.environment ())
                        in
                        Fun.protect
                          ~finally:(fun () ->
                            ignore
                              (Unix.close_process_full
                                 (ic, oc, ec));
                            try Sys.remove config_path
                            with Sys_error _ -> ())
                          (fun () ->
                            output_string oc body;
                            close_out oc;
                            let buf = Buffer.create 1024 in
                            (try
                               while true do
                                 Buffer.add_channel buf ic 4096
                               done
                             with End_of_file -> ());
                            Buffer.contents buf)
                      with Unix.Unix_error _ | Sys_error _ -> ""
                    in
                    match Json.parse result with
                    | Ok json ->
                        let data =
                          match get "data" json with
                          | Some (Json.Object _ as data) -> data
                          | _ -> json
                        in
                        let fresh =
                          String.trim
                            (get_string_default "accessToken" ""
                               data)
                        in
                        if fresh <> "" then begin
                          let token = format_cline_token fresh in
                          let expires_at =
                            match get_float "expiresAt" data with
                            | Some value when value > 0.0 -> value
                            | _ -> now +. 3600000.0
                          in
                          cline_token_cache :=
                            Some (token, expires_at);
                          Some token
                        end
                        else if access <> "" then
                          Some (format_cline_token access)
                        else None
                    | Error _ ->
                        if access <> "" then
                          Some (format_cline_token access)
                        else None
                  end
                  else if access <> "" then begin
                    let token = format_cline_token access in
                    cline_token_cache := Some (token, expires_at);
                    Some token
                  end
                  else None)))

let local_freebuff_token () =
  let from_env name =
    match Sys.getenv_opt name with
    | Some token when String.trim token <> "" ->
        Some (String.trim token)
    | _ -> None
  in
  match from_env "FREEBUFF_API_KEY" with
  | Some _ as token -> token
  | None -> (
      match from_env "CODEBUFF_API_KEY" with
      | Some _ as token -> token
      | None -> (
          let path =
            match Sys.getenv_opt "FREEBUFF_CREDENTIALS_PATH" with
            | Some path when String.trim path <> "" ->
                String.trim path
            | _ -> (
                match Sys.getenv_opt "MANICODE_CREDENTIALS_PATH" with
                | Some path when String.trim path <> "" ->
                    String.trim path
                | _ ->
                    home_path
                      [ ".config"; "manicode"; "credentials.json" ])
          in
          match read_json_file path with
          | Some json -> (
              match get "default" json with
              | Some entry ->
                  let token =
                    String.trim
                      (get_string_default "authToken" "" entry)
                  in
                  if token = "" then None else Some token
              | None -> None)
          | None -> None))

(* Effective credential pool: configured keys, else the
   local cline/freebuff token. [local_token_missing] names
   the explicit error when such a group has neither. *)
let effective_keys provider group =
  let raw = dedup_strings (get_strings "keys" group) in
  if
    get_string_default "credentialMode" "group" group = "provider"
  then group_keys provider group
  else if raw <> [] then raw
  else if is_cline_group provider group then
    (* local token before the provider-key fallback
       (resolveGroupApiKeys) *)
    match local_cline_token () with
    | Some token -> [ token ]
    | None -> group_keys provider group
  else if is_freebuff_group provider group then
    match local_freebuff_token () with
    | Some token -> [ token ]
    | None -> group_keys provider group
  else group_keys provider group

let local_token_missing provider group =
  if effective_keys provider group <> [] then None
  else if is_cline_group provider group then
    match local_cline_token () with
    | Some _ -> None
    | None ->
        Some
          "cxu: no local Cline token found            (~/.cline/data/settings/providers.json or            CLINE_API_KEY); log in with Cline or add a key to            the group"
  else if is_freebuff_group provider group then
    match local_freebuff_token () with
    | Some _ -> None
    | None ->
        Some
          "cxu: no local Freebuff token found            (~/.config/manicode/credentials.json or            FREEBUFF_API_KEY); log in with Freebuff or add a            key to the group"
  else None

let shell_quote text =
  "'" ^ String.concat "'\\''" (String.split_on_char '\'' text) ^ "'"

let redact_url url =
  match String.index_opt url '?' with
  | Some i -> String.sub url 0 i ^ "?key=***"
  | None -> url

(* prepareModelsEndpoint (providerModels.ts, axonhub
   convention): trailing # = raw base + /models; anthropic
   strips /anthropic|/claude; gemini /v1beta (or /openai);
   bigmodel paas v4; default /v1/models unless versioned *)
let prepare_models_endpoint protocol raw_base =
  let lower = String.lowercase_ascii raw_base in
  let contains needle =
    let n = String.length needle in
    let rec go i =
      i + n <= String.length lower
      && (String.sub lower i n = needle || go (i + 1))
    in
    go 0
  in
  let base = strip_trailing_slash (String.trim raw_base) in
  let base, raw =
    if Filename.check_suffix base "#" then
      ( strip_trailing_slash
          (String.sub base 0 (String.length base - 1)),
        true )
    else (base, false)
  in
  let strip_suffix_ci suffix text =
    let lt = String.lowercase_ascii text in
    if Filename.check_suffix lt suffix then
      String.sub text 0 (String.length text - String.length suffix)
    else text
  in
  let anthropic =
    protocol = "anthropic" || contains "anthropic"
    || contains "claude"
  in
  let gemini =
    protocol = "gemini" || contains "generativelanguage.googleapis.com"
    || contains "gemini"
  in
  if protocol = "cohere" then
    let base = strip_suffix_ci "/v2" base in
    if Filename.check_suffix base "/v1" then base ^ "/models"
    else base ^ "/v1/models"
  else if anthropic then
    let base =
      base |> strip_suffix_ci "/anthropic"
      |> strip_suffix_ci "/claude"
    in
    if raw || Filename.check_suffix base "/v1" then base ^ "/models"
    else base ^ "/v1/models"
  else if gemini then
    if
      Filename.check_suffix base "/v1"
      || Filename.check_suffix base "/v1beta"
      || Filename.check_suffix (String.lowercase_ascii base) "/openai"
      || contains "/v1/"
      || contains "/v1beta/"
    then base ^ "/models"
    else base ^ "/v1beta/models"
  else if contains "bigmodel.cn" || contains "open.bigmodel" then
    if contains "/paas/v4" || contains "/v4" then base ^ "/models"
    else
      let trimmed =
        base |> strip_suffix_ci "/v4" |> strip_suffix_ci "/paas/v4"
      in
      trimmed ^ "/api/paas/v4/models"
  else if raw then base ^ "/models"
  else if has_version_segment base then base ^ "/models"
  else base ^ "/v1/models"

(* parseModelDescriptors + modelCapabilities: reasoning
   efforts / context window / max output from the many
   upstream spellings, nested capabilities/metadata too *)
let descriptor_capabilities entry =
  let nested name =
    match get name entry with
    | Some (Json.Object _ as json) -> json
    | _ -> Json.Object []
  in
  let caps = nested "capabilities" in
  let meta = nested "metadata" in
  let efforts =
    List.concat_map
      (fun (json, field) -> get_strings field json)
      [
        (entry, "supportedReasoningEfforts");
        (entry, "supported_reasoning_efforts");
        (entry, "reasoningEfforts");
        (entry, "reasoning_efforts");
        (entry, "reasoningLevels");
        (entry, "reasoning_levels");
        (entry, "efforts");
        (caps, "supportedReasoningEfforts");
        (caps, "supported_reasoning_efforts");
        (caps, "reasoningEfforts");
        (caps, "reasoning_efforts");
        (meta, "supportedReasoningEfforts");
        (meta, "supported_reasoning_efforts");
      ]
    |> List.map String.lowercase_ascii
    |> dedup_strings
  in
  let first_positive fields =
    List.find_map
      (fun (json, field) ->
        match get_int field json with
        | Some value when value > 0 -> Some value
        | _ -> None)
      fields
  in
  let context =
    first_positive
      [
        (entry, "contextWindow");
        (entry, "context_window");
        (entry, "maxContextWindow");
        (entry, "max_context_window");
        (caps, "contextWindow");
        (caps, "context_window");
        (meta, "contextWindow");
        (meta, "context_window");
      ]
  in
  let max_output =
    first_positive
      [
        (entry, "maxOutputTokens");
        (entry, "max_output_tokens");
        (entry, "maxTokens");
        (entry, "max_tokens");
        (caps, "maxOutputTokens");
        (caps, "max_output_tokens");
        (meta, "maxOutputTokens");
        (meta, "max_output_tokens");
      ]
  in
  let fields =
    (if efforts = [] then []
     else [ ("reasoningEfforts", strings_json efforts) ])
    @ (match context with
       | Some value -> [ ("contextWindow", num_int value) ]
       | None -> [])
    @ (match max_output with
       | Some value -> [ ("maxOutputTokens", num_int value) ]
       | None -> [])
  in
  if fields = [] then None
  else
    Some
      (Json.Object (fields @ [ ("source", Json.String "upstream") ]))

let fetch_models_full provider group =
  let base = group_base_url provider group in
  if base = "" then Error "Base URL is required"
  else if
    effective_keys provider group = []
    && get_string_default "authType" "inherit" group <> "none"
    && not (is_free_group provider group)
  then
    (* web semantics: a group-mode group needs its own key;
       only credentialMode=provider inherits the provider
       key. Fetching keyless just surfaces a bare upstream
       401, so name the missing step instead. *)
    Error
      "no API key for this group: add one first (Key \
       rotation pool -> Add key), or set credentialMode=provider \
       to inherit the provider key"
  else
    let protocol = group_protocol group in
    let url = prepare_models_endpoint protocol base in
    let key =
      match effective_keys provider group with
      | first :: _ -> first
      | [] -> ""
    in
    let auth_type =
      get_string_default "authType" "inherit" group
    in
    let headers, url =
      if key = "" || auth_type = "none" then ([], url)
      else if
        auth_type = "google_query_key" && protocol = "gemini"
      then ([], url ^ "?key=" ^ uri_encode_component key)
      else if auth_type = "google_query_key" then
        ([ "x-goog-api-key: " ^ key ], url)
      else
        let bearer = [ "Authorization: Bearer " ^ key ] in
        if
          auth_type = "anthropic"
          || (auth_type = "inherit" && protocol = "anthropic")
        then
          ( [
              "x-api-key: " ^ key;
              "anthropic-version: 2023-06-01";
            ]
            @ bearer,
            url )
        else if
          auth_type = "google_api_key"
          || (auth_type = "inherit" && protocol = "gemini")
        then ([ "x-goog-api-key: " ^ key ] @ bearer, url)
        else (bearer, url)
    in
    (* headers/url (may carry the key) go via curl config on
       stdin, never argv where ps would show them *)
    let ic, oc, _ec =
      Unix.open_process_args_full "curl"
        [|
          "curl"; "-s"; "-L"; "--max-filesize"; "10485760";
          "-m"; "12"; "-K"; "-"; "-w";
          "\nCXU_HTTP_STATUS:%{http_code}";
        |]
        (Unix.environment ())
    in
    let config_escape = curl_config_escape in
    output_string oc
      ("header = \"Accept: application/json\"\n"
       ^ "header = \"User-Agent: claude-cli/1.0.0 (external, cli)\"\n"
       ^ String.concat ""
           (List.map
              (fun header ->
                "header = \"" ^ config_escape header ^ "\"\n")
              headers)
       ^ "url = \"" ^ config_escape url ^ "\"\n");
    close_out oc;
    let raw_body =
      let buf = Buffer.create 4096 in
      (try
         while true do
           Buffer.add_channel buf ic 4096
         done
       with End_of_file -> ());
      Buffer.contents buf
    in
    let status = Unix.close_process_full (ic, oc, _ec) in
    let body, http_status =
      let marker = "\nCXU_HTTP_STATUS:" in
      let rec find i =
        if i + String.length marker > String.length raw_body then
          None
        else if
          String.sub raw_body i (String.length marker) = marker
        then Some i
        else find (i + 1)
      in
      match find 0 with
      | Some index ->
          ( String.sub raw_body 0 index,
            int_of_string_opt
              (String.trim
                 (String.sub raw_body
                    (index + String.length marker)
                    (String.length raw_body - index
                     - String.length marker))) )
      | None -> (raw_body, None)
    in
    match status with
    | Unix.WEXITED 0 -> (
        match http_status with
        | Some code when code < 200 || code >= 300 ->
            Error
              (Printf.sprintf
                 "Failed to fetch models: HTTP %d%s" code
                 (if body = "" then ""
                  else
                    " — "
                    ^ String.sub body 0
                        (min 200 (String.length body))))
        | _ -> (
            match Json.parse body with
            | Error _ ->
                Error
                  ("model list is not JSON from "
                   ^ redact_url url ^ ": "
                   ^ String.sub body 0
                       (min 120 (String.length body)))
            | Ok json ->
                let items =
                  match json with
                  | Json.Array items -> items
                  | _ ->
                      let from field =
                        match get field json with
                        | Some (Json.Array items) -> items
                        | _ -> []
                      in
                      let nested =
                        match get "data" json with
                        | Some data -> (
                            match get "models" data with
                            | Some (Json.Array items) -> items
                            | _ -> [])
                        | None -> []
                      in
                      from "data" @ from "models" @ nested
                in
                let strip_models_prefix name =
                  let name = String.trim name in
                  if
                    String.length name > 7
                    && String.sub name 0 7 = "models/"
                  then
                    String.sub name 7 (String.length name - 7)
                  else name
                in
                let descriptors =
                  List.filter_map
                    (fun item ->
                      let name =
                        match item with
                        | Json.String name -> Some name
                        | _ ->
                            List.find_map
                              (fun field -> get_string field item)
                              [
                                "id"; "model"; "name";
                                "baseModelId"; "displayName";
                              ]
                      in
                      match name with
                      | Some name
                        when String.trim name <> "" ->
                          Some
                            ( strip_models_prefix name,
                              descriptor_capabilities item )
                      | _ -> None)
                    items
                in
                let models =
                  descriptors |> List.map fst |> dedup_strings
                  |> List.sort (fun a b ->
                         String.compare
                           (String.lowercase_ascii a)
                           (String.lowercase_ascii b))
                in
                if models = [] then
                  Error "No models found in provider response"
                else
                  let capabilities =
                    List.filter_map
                      (fun (model, caps) ->
                        Option.map (fun caps -> (model, caps)) caps)
                      descriptors
                  in
                  Ok (models, Json.Object capabilities)))
    | Unix.WEXITED 28 ->
        Error
          ("fetch models timed out after 12s: " ^ redact_url url
           ^ " (check the relay/network and retry)")
    | _ -> Error ("curl failed fetching " ^ redact_url url)

let fetch_models provider group =
  Result.map fst (fetch_models_full provider group)

(* ---- local gateway (per-request key rotation) ----

   Sync points each cxu-* provider at a loopback gateway
   run by this plugin (sibling [cxu gateway-serve]), so
   multi-key rotation, model/status mapping, request
   limits, quota and priority/weight group routing take
   effect per request, not only at sync time. Real keys
   stay in cxu.json; the opencode config only carries a
   placeholder. Disable with /cxu-replay off (direct
   baseURL + sync-time key pick, the v1 behaviour). *)

let gateway_state_path () =
  Filename.concat (config_dir ()) "cxu-gateway.json"

let gateway_log_path () =
  Filename.concat (config_dir ()) "cxu-gateway.log"

let stats_path () =
  match Sys.getenv_opt "CXU_STATS" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "cxu-requests.jsonl"

(* ---- gateway stats charts ----
   Text rendering of the analytics semantics (dimension share
   + time trend): request share per provider/group and per
   model, and request volume over time buckets. Bars scale
   to the largest row at a fixed width; '#' is the success
   (2xx) segment and 'x' the error segment, split in
   proportion to the row's own success/error counts. *)

let stats_chart_width = 30
let stats_chart_max_rows = 15
let stats_chart_max_buckets = 24

(* Reference GatewayCharts formatCount/formatMoney, exact
   thresholds and precision: counts abbreviate at K/M/B
   with one decimal, plain rounded integer below 1000;
   money is $ + 0 decimals from 100, 2 from 1, else 4;
   non-finite renders as an em dash in both. *)
let stats_format_count n =
  if not (Float.is_finite n) then "\xe2\x80\x94"
  else
    let abs = Float.abs n in
    if abs >= 1_000_000_000.0 then
      Printf.sprintf "%.1fB" (n /. 1_000_000_000.0)
    else if abs >= 1_000_000.0 then
      Printf.sprintf "%.1fM" (n /. 1_000_000.0)
    else if abs >= 1_000.0 then
      Printf.sprintf "%.1fK" (n /. 1_000.0)
    else
      (* JS Math.round is floor (n + 0.5), not half-away *)
      string_of_int (int_of_float (floor (n +. 0.5)))

let stats_format_money n =
  if not (Float.is_finite n) then "\xe2\x80\x94"
  else if Float.abs n >= 100.0 then Printf.sprintf "$%.0f" n
  else if Float.abs n >= 1.0 then Printf.sprintf "$%.2f" n
  else Printf.sprintf "$%.4f" n

(* Reference range filters. RangeTabs keys map to rolling
   day windows (GatewayCharts RANGE_DAYS: all 365, month
   30, week 7, day 1) and the backend keeps
   created_at >= now - days, no upper bound; "all" is a
   365-day window, not unbounded. Analytics start/end
   dates are local YYYY-MM-DD, end inclusive
   (parseAnalyticsRange: defaults now-29d..now, reversed
   bounds swap, span capped at 366 days). *)
let stats_day_ms = 86_400_000.0

let stats_range_days = function
  | "all" -> Some 365
  | "month" -> Some 30
  | "week" -> Some 7
  | "day" -> Some 1
  | _ -> None

let stats_parse_day_ms ~end_of_day text =
  let digit i =
    let c = text.[i] in
    c >= '0' && c <= '9'
  in
  if
    String.length text <> 10
    || text.[4] <> '-' || text.[7] <> '-'
    || not
         (digit 0 && digit 1 && digit 2 && digit 3 && digit 5
         && digit 6 && digit 8 && digit 9)
  then None
  else
    let year = int_of_string (String.sub text 0 4) in
    let month = int_of_string (String.sub text 5 2) in
    let day = int_of_string (String.sub text 8 2) in
    let tm =
      {
        Unix.tm_sec = (if end_of_day then 59 else 0);
        tm_min = (if end_of_day then 59 else 0);
        tm_hour = (if end_of_day then 23 else 0);
        tm_mday = day;
        tm_mon = month - 1;
        tm_year = year - 1900;
        tm_wday = 0;
        tm_yday = 0;
        tm_isdst = false;
      }
    in
    let seconds, normalized = Unix.mktime tm in
    (* mktime normalizes impossible dates (Feb 30 rolls
       into March); the reference Date parse rejects or
       shifts them, so require an exact round trip. *)
    if
      normalized.Unix.tm_year = year - 1900
      && normalized.Unix.tm_mon = month - 1
      && normalized.Unix.tm_mday = day
    then
      Some
        (seconds *. 1000.0 +. if end_of_day then 999.0 else 0.0)
    else None

(* Bounds for an explicit start/end date filter, following
   parseAnalyticsRange defaults/swap/cap. Unparseable
   dates fall back to the defaults, as in the reference. *)
let stats_analytics_bounds ~now_ms ~start_date ~end_date =
  let end_ms =
    match end_date with
    | Some text -> (
        match stats_parse_day_ms ~end_of_day:true text with
        | Some ms -> ms
        | None -> now_ms)
    | None -> now_ms
  in
  let start_ms =
    match start_date with
    | Some text -> (
        match stats_parse_day_ms ~end_of_day:false text with
        | Some ms -> ms
        | None -> now_ms -. (29.0 *. stats_day_ms))
    | None -> now_ms -. (29.0 *. stats_day_ms)
  in
  let start_ms, end_ms =
    if start_ms > end_ms then (end_ms, start_ms)
    else (start_ms, end_ms)
  in
  let start_ms =
    if end_ms -. start_ms > 366.0 *. stats_day_ms then
      end_ms -. (366.0 *. stats_day_ms)
    else start_ms
  in
  (start_ms, end_ms)

let stats_entry_in_bounds ~start_ms ~end_ms json =
  match get_float "at" json with
  | Some at -> at >= start_ms && at <= end_ms
  | None -> false

let stats_bar ~max_count ~count ~success =
  if count <= 0 || max_count <= 0 then ""
  else
    let cells =
      max 1
        (int_of_float
           (Float.round
              (float_of_int stats_chart_width
               *. float_of_int count
               /. float_of_int max_count)))
    in
    let success = max 0 (min count success) in
    let errors = count - success in
    let success_cells =
      if success = 0 then 0
      else if errors = 0 then cells
      else if cells = 1 then if success >= errors then 1 else 0
      else
        (* keep both segments visible when both are present *)
        let raw =
          int_of_float
            (Float.round
               (float_of_int cells *. float_of_int success
                /. float_of_int count))
        in
        max 1 (min (cells - 1) raw)
    in
    String.make success_cells '#'
    ^ String.make (cells - success_cells) 'x'

(* RankLegend rank (#1, #2, ...) prefixes each row, in
   sorted order; the folded (other) row ranks last.
   [entries] is (name, count, success) per dimension value.
   Rows sort by count descending (name ascending on ties);
   past [stats_chart_max_rows] the tail folds into one
   "(other)" row so shares still add up to the total. *)
let stats_dimension_chart_lines ~title ~total entries =
  let sorted =
    List.sort
      (fun (a_name, a_count, _) (b_name, b_count, _) ->
        if a_count <> b_count then compare b_count a_count
        else String.compare a_name b_name)
      entries
  in
  let rows =
    if List.length sorted <= stats_chart_max_rows then sorted
    else
      let rec take n = function
        | [] -> ([], [])
        | x :: rest ->
            if n <= 0 then ([], x :: rest)
            else
              let head, tail = take (n - 1) rest in
              (x :: head, tail)
      in
      let head, tail = take stats_chart_max_rows sorted in
      let other_count, other_success =
        List.fold_left
          (fun (count, success) (_, c, s) -> (count + c, success + s))
          (0, 0) tail
      in
      head @ [ ("(other)", other_count, other_success) ]
  in
  let max_count =
    List.fold_left (fun m (_, count, _) -> max m count) 0 rows
  in
  let name_width =
    List.fold_left
      (fun m (name, _, _) -> max m (String.length name))
      0 rows
  in
  title
  :: List.mapi
       (fun rank (name, count, success) ->
         Printf.sprintf "  #%d %-*s |%-*s| %s (%.1f%%)"
           (rank + 1) name_width name stats_chart_width
           (stats_bar ~max_count ~count ~success)
           (stats_format_count (float_of_int count))
           (if total > 0 then
              100.0 *. float_of_int count /. float_of_int total
            else 0.0))
       rows

(* Metric share chart (tokens, cost): [entries] is
   (name, value) per dimension value, values already
   clamped non-negative by the caller. Same layout, sort
   and (other) folding as the request dimension chart;
   bars are all '#' scaled to the largest row. Returns []
   when the metric total is not positive, so logs without
   usage/cost fields keep the previous output unchanged. *)
let stats_metric_chart_lines ~title ~format_value entries =
  let total =
    List.fold_left (fun acc (_, value) -> acc +. value) 0.0 entries
  in
  if total <= 0.0 then []
  else
    let sorted =
      List.sort
        (fun (a_name, a_value) (b_name, b_value) ->
          if a_value <> b_value then compare b_value a_value
          else String.compare a_name b_name)
        entries
    in
    let rows =
      if List.length sorted <= stats_chart_max_rows then sorted
      else
        let rec take n = function
          | [] -> ([], [])
          | x :: rest ->
              if n <= 0 then ([], x :: rest)
              else
                let head, tail = take (n - 1) rest in
                (x :: head, tail)
        in
        let head, tail = take stats_chart_max_rows sorted in
        let other =
          List.fold_left
            (fun acc (_, value) -> acc +. value)
            0.0 tail
        in
        head @ [ ("(other)", other) ]
    in
    let max_value =
      List.fold_left (fun m (_, value) -> max m value) 0.0 rows
    in
    let name_width =
      List.fold_left
        (fun m (name, _) -> max m (String.length name))
        0 rows
    in
    let bar value =
      if value <= 0.0 || max_value <= 0.0 then ""
      else
        String.make
          (max 1
             (int_of_float
                (Float.round
                   (float_of_int stats_chart_width *. value
                    /. max_value))))
          '#'
    in
    title
    :: List.mapi
         (fun rank (name, value) ->
           Printf.sprintf "  #%d %-*s |%-*s| %s (%.1f%%)"
             (rank + 1) name_width name stats_chart_width
             (bar value)
             (format_value value)
             (100.0 *. value /. total))
         rows

(* Requests+cost bars, the reference ReqCostBars dual-axis
   semantics in text: the '#' bar is the request count
   scaled to the largest count, the 'o' marker is the cost
   scaled independently to the largest cost (the web chart
   overlays a cost line+dots on count bars with a money
   axis on the right), so a row can be short on requests
   yet carry the cost marker at the far right. [entries]
   is (name, count, cost), cost clamped non-negative by
   the caller; rows sort by count descending (name
   ascending on ties) and fold past [stats_chart_max_rows]
   into "(other)" summing both metrics. Returns [] when
   the cost total is not positive, so logs without cost
   fields keep the previous output unchanged. *)
let stats_req_cost_chart_lines ~title entries =
  let total_cost =
    List.fold_left (fun acc (_, _, cost) -> acc +. cost) 0.0 entries
  in
  if total_cost <= 0.0 then []
  else
    let sorted =
      List.sort
        (fun (a_name, a_count, _) (b_name, b_count, _) ->
          if a_count <> b_count then compare b_count a_count
          else String.compare a_name b_name)
        entries
    in
    let rows =
      if List.length sorted <= stats_chart_max_rows then sorted
      else
        let rec take n = function
          | [] -> ([], [])
          | x :: rest ->
              if n <= 0 then ([], x :: rest)
              else
                let head, tail = take (n - 1) rest in
                (x :: head, tail)
        in
        let head, tail = take stats_chart_max_rows sorted in
        let other =
          List.fold_left
            (fun (_, count, cost) (_, count', cost') ->
              ("(other)", count + count', cost +. cost'))
            ("(other)", 0, 0.0) tail
        in
        head @ [ other ]
    in
    let max_count =
      List.fold_left (fun m (_, count, _) -> max m count) 0 rows
    in
    let max_cost =
      List.fold_left (fun m (_, _, cost) -> max m cost) 0.0 rows
    in
    let name_width =
      List.fold_left
        (fun m (name, _, _) -> max m (String.length name))
        0 rows
    in
    let field count cost =
      let cells =
        if count <= 0 || max_count <= 0 then 0
        else
          max 1
            (int_of_float
               (Float.round
                  (float_of_int stats_chart_width
                   *. float_of_int count
                   /. float_of_int max_count)))
      in
      let marker =
        if max_cost <= 0.0 then 0
        else
          int_of_float
            (Float.round
               (float_of_int (stats_chart_width - 1) *. cost
                /. max_cost))
      in
      String.init stats_chart_width (fun i ->
          if i = marker then 'o'
          else if i < cells then '#'
          else ' ')
    in
    title
    :: List.mapi
         (fun rank (name, count, cost) ->
           Printf.sprintf "  #%d %-*s |%s| %s %s" (rank + 1)
             name_width name (field count cost)
             (stats_format_count (float_of_int count))
             (stats_format_money cost))
         rows
    @ [
        Printf.sprintf "  axis: requests 0..%s, cost %s..%s"
          (stats_format_count (float_of_int max_count))
          (stats_format_money 0.0)
          (stats_format_money max_cost);
      ]

(* Grouped token bars, the reference TokenGroupedBars
   semantics in text: per dimension value, input/output/
   cached as separate bars all scaled to the largest
   single series value across rows (not to the row total),
   series told apart by fill character where the web chart
   uses opacity steps of one colour. Cached input is a
   subset of input, plotted alongside for comparison, so
   the row total and share stay input+output. [entries]
   is (name, input, output, cached), values clamped
   non-negative by the caller; rows sort by input+output
   descending (name ascending on ties) and fold past
   [stats_chart_max_rows] into "(other)" like the other
   dimension charts. The cached series only renders when
   [show_cached] (some entry actually logged the field),
   and [] comes back when nothing is positive so logs
   without usage keep the previous output unchanged. *)
let stats_grouped_token_chart_lines ~title ~show_cached entries =
  let grand =
    List.fold_left
      (fun acc (_, input, output, _) -> acc + input + output)
      0 entries
  in
  let any_positive =
    List.exists
      (fun (_, input, output, cached) ->
        input > 0 || output > 0 || cached > 0)
      entries
  in
  if not any_positive then []
  else
    let sorted =
      List.sort
        (fun (a_name, a_in, a_out, a_cached)
             (b_name, b_in, b_out, b_cached) ->
          let a_total = a_in + a_out and b_total = b_in + b_out in
          if a_total <> b_total then compare b_total a_total
          else if a_cached <> b_cached then
            compare b_cached a_cached
          else String.compare a_name b_name)
        entries
    in
    let rows =
      if List.length sorted <= stats_chart_max_rows then sorted
      else
        let rec take n = function
          | [] -> ([], [])
          | x :: rest ->
              if n <= 0 then ([], x :: rest)
              else
                let head, tail = take (n - 1) rest in
                (x :: head, tail)
        in
        let head, tail = take stats_chart_max_rows sorted in
        let other =
          List.fold_left
            (fun (_, i, o, c) (_, i', o', c') ->
              ("(other)", i + i', o + o', c + c'))
            ("(other)", 0, 0, 0) tail
        in
        head @ [ other ]
    in
    let max_value =
      List.fold_left
        (fun m (_, input, output, cached) ->
          max m (max input (max output cached)))
        0 rows
    in
    let bar fill value =
      if value <= 0 || max_value <= 0 then ""
      else
        String.make
          (max 1
             (int_of_float
                (Float.round
                   (float_of_int stats_chart_width
                    *. float_of_int value
                    /. float_of_int max_value))))
          fill
    in
    let series label fill value =
      Printf.sprintf "    %-6s |%-*s| %s" label
        stats_chart_width (bar fill value)
        (stats_format_count (float_of_int value))
    in
    title
    :: List.concat
         (List.mapi
            (fun rank (name, input, output, cached) ->
              Printf.sprintf "  #%d %s total %s (%.1f%%)"
                (rank + 1) name
             (stats_format_count
                (float_of_int (input + output)))
             (if grand > 0 then
                100.0
                *. float_of_int (input + output)
                /. float_of_int grand
              else 0.0)
           :: series "in" '#' input
           :: series "out" '=' output
              :: (if show_cached then
                    [ series "cached" '.' cached ]
                  else []))
            rows)

(* Shared bucket plan for the trend charts: bucket size is
   an hour when that fits the bucket cap, else a day, else
   whole multiples of a day. Empty buckets between the
   first and last sample stay as zero rows so gaps in
   traffic are visible. Bucket starts align to the epoch;
   labels render in local time. *)
let stats_trend_plan ats =
  match ats with
  | [] -> None
  | _ ->
      let min_at, max_at =
        List.fold_left
          (fun (lo, hi) at -> (min lo at, max hi at))
          (Float.infinity, Float.neg_infinity)
          ats
      in
      let hour_ms = 3600000.0 in
      let day_ms = 86400000.0 in
      let bucket_count size =
        int_of_float (floor (max_at /. size) -. floor (min_at /. size))
        + 1
      in
      let size, size_label =
        if bucket_count hour_ms <= stats_chart_max_buckets then
          (hour_ms, "hour")
        else if bucket_count day_ms <= stats_chart_max_buckets then
          (day_ms, "day")
        else
          let days =
            int_of_float
              (ceil
                 (float_of_int (bucket_count day_ms)
                  /. float_of_int stats_chart_max_buckets))
          in
          (float_of_int days *. day_ms,
           Printf.sprintf "%d-day" days)
      in
      let first_bucket = floor (min_at /. size) in
      Some (size, size_label, first_bucket, bucket_count size)

let stats_bucket_index ~size ~first_bucket at =
  int_of_float (floor (at /. size) -. first_bucket)

let stats_bucket_label ~size ~first_bucket index =
  let start_s =
    (first_bucket +. float_of_int index) *. size /. 1000.0
  in
  let tm = Unix.localtime start_s in
  if size < 86400000.0 then
    Printf.sprintf "%04d-%02d-%02d %02d:00"
      (tm.Unix.tm_year + 1900)
      (tm.Unix.tm_mon + 1) tm.Unix.tm_mday tm.Unix.tm_hour
  else
    Printf.sprintf "%04d-%02d-%02d" (tm.Unix.tm_year + 1900)
      (tm.Unix.tm_mon + 1) tm.Unix.tm_mday

(* [samples] is (at_ms, success) for entries that carry a
   usable timestamp; [total] counts every entry so the
   untimestamped remainder is reported, not dropped. *)
let stats_trend_chart_lines ~total samples =
  match stats_trend_plan (List.map fst samples) with
  | None ->
      [ "requests over time:"; "  (no timestamps logged)" ]
  | Some (size, size_label, first_bucket, buckets) ->
      let counts = Array.make buckets 0 in
      let successes = Array.make buckets 0 in
      List.iter
        (fun (at, success) ->
          let index = stats_bucket_index ~size ~first_bucket at in
          if index >= 0 && index < buckets then begin
            counts.(index) <- counts.(index) + 1;
            if success then
              successes.(index) <- successes.(index) + 1
          end)
        samples;
      let max_count = Array.fold_left max 0 counts in
      Printf.sprintf
        "requests over time (%s buckets, # success 2xx, x \
         error):"
        size_label
      :: List.init buckets (fun index ->
             Printf.sprintf "  %s |%-*s| %s"
               (stats_bucket_label ~size ~first_bucket index)
               stats_chart_width
               (stats_bar ~max_count ~count:counts.(index)
                  ~success:successes.(index))
               (stats_format_count
                  (float_of_int counts.(index))))
      @ (let missing = total - List.length samples in
         if missing > 0 then
           [
             Printf.sprintf
               "  (%d requests without timestamp not shown)"
               missing;
           ]
         else [])

(* Metric trend (tokens, cost over time): the multi-metric
   half of the reference daily combo chart, where count,
   tokens and cost each scale to their own maximum.
   [samples] is (at_ms, value) for timestamped entries
   carrying the metric, values clamped non-negative by the
   caller; [missing] counts metric-carrying entries with
   no usable timestamp. Returns [] when there is nothing
   positive to chart, so logs without the metric keep the
   previous output unchanged. *)
let stats_metric_trend_chart_lines ~title ~format_value ~missing
    samples =
  let total =
    List.fold_left (fun acc (_, value) -> acc +. value) 0.0 samples
  in
  if total <= 0.0 then []
  else
    match stats_trend_plan (List.map fst samples) with
    | None -> []
    | Some (size, size_label, first_bucket, buckets) ->
        let sums = Array.make buckets 0.0 in
        List.iter
          (fun (at, value) ->
            let index = stats_bucket_index ~size ~first_bucket at in
            if index >= 0 && index < buckets then
              sums.(index) <- sums.(index) +. value)
          samples;
        let max_value = Array.fold_left max 0.0 sums in
        let bar value =
          if value <= 0.0 || max_value <= 0.0 then ""
          else
            String.make
              (max 1
                 (int_of_float
                    (Float.round
                       (float_of_int stats_chart_width *. value
                        /. max_value))))
              '#'
        in
        Printf.sprintf "%s (%s buckets):" title size_label
        :: List.init buckets (fun index ->
               Printf.sprintf "  %s |%-*s| %s"
                 (stats_bucket_label ~size ~first_bucket index)
                 stats_chart_width (bar sums.(index))
                 (format_value sums.(index)))
        @ (if missing > 0 then
             [
               Printf.sprintf
                 "  (%d requests without timestamp not shown)"
                 missing;
             ]
           else [])

(* Chart section for parsed stats entries; [] when there is
   nothing to chart. Missing fields degrade the same way as
   the text summary: provider/group/model default to "?",
   a missing status counts as an error, a missing or
   non-positive [at] only excludes the entry from the trend. *)
let stats_chart_lines entries =
  match entries with
  | [] -> []
  | _ ->
      let total = List.length entries in
      let is_success json =
        let status =
          Option.value (get_int "status" json) ~default:0
        in
        status >= 200 && status < 300
      in
      let aggregate key_of =
        let table = Hashtbl.create 16 in
        List.iter
          (fun json ->
            let key = key_of json in
            let count, success =
              Option.value (Hashtbl.find_opt table key)
                ~default:(0, 0)
            in
            Hashtbl.replace table key
              (count + 1, success + if is_success json then 1 else 0))
          entries;
        Hashtbl.fold
          (fun name (count, success) acc ->
            (name, count, success) :: acc)
          table []
      in
      let samples =
        List.filter_map
          (fun json ->
            match get_float "at" json with
            | Some at when at > 0.0 -> Some (at, is_success json)
            | _ -> None)
          entries
      in
      "charts:"
      :: stats_dimension_chart_lines
           ~title:
             "requests by provider/group (# success 2xx, x \
              error):"
           ~total
           (aggregate (fun json ->
                get_string_default "provider" "?" json
                ^ "/"
                ^ get_string_default "group" "?" json))
      @ stats_dimension_chart_lines
          ~title:"requests by model (# success 2xx, x error):"
          ~total
          (aggregate (fun json ->
               get_string_default "model" "?" json))
      @ (let aggregate_metric key_of value_of =
           let table = Hashtbl.create 16 in
           List.iter
             (fun json ->
               let key = key_of json in
               let value =
                 Option.value (Hashtbl.find_opt table key)
                   ~default:0.0
               in
               Hashtbl.replace table key (value +. value_of json))
             entries;
           Hashtbl.fold
             (fun name value acc -> (name, value) :: acc)
             table []
         in
         let group_key json =
           get_string_default "provider" "?" json
           ^ "/"
           ^ get_string_default "group" "?" json
         in
         let model_key json =
           get_string_default "model" "?" json
         in
         let cost_of json =
           max 0.0
             (Option.value (get_float "costUsd" json) ~default:0.0)
         in
         let missing_note present label =
           let missing =
             List.length
               (List.filter (fun json -> not (present json)) entries)
           in
           if missing > 0 then
             [
               Printf.sprintf
                 "  (%d requests without %s not shown)" missing
                 label;
             ]
           else []
         in
         let aggregate_grouped key_of =
           let table = Hashtbl.create 16 in
           let field name json =
             max 0
               (Option.value (get_int name json) ~default:0)
           in
           List.iter
             (fun json ->
               let key = key_of json in
               let input, output, cached =
                 Option.value (Hashtbl.find_opt table key)
                   ~default:(0, 0, 0)
               in
               Hashtbl.replace table key
                 ( input + field "inputTokens" json,
                   output + field "outputTokens" json,
                   cached + field "cachedInputTokens" json ))
             entries;
           Hashtbl.fold
             (fun name (input, output, cached) acc ->
               (name, input, output, cached) :: acc)
             table []
         in
         let show_cached =
           List.exists
             (fun json -> get_int "cachedInputTokens" json <> None)
             entries
         in
         let grouped_title dimension =
           if show_cached then
             Printf.sprintf
               "tokens by %s (in/out/cached, # in, = out, . \
                cached):"
               dimension
           else
             Printf.sprintf
               "tokens by %s (in/out, # in, = out):" dimension
         in
         let token_lines =
           stats_grouped_token_chart_lines
             ~title:(grouped_title "provider/group") ~show_cached
             (aggregate_grouped group_key)
           @ stats_grouped_token_chart_lines
               ~title:(grouped_title "model") ~show_cached
               (aggregate_grouped model_key)
         in
         let cost_lines =
           stats_metric_chart_lines
             ~title:"cost by provider/group (USD):"
             ~format_value:stats_format_money
             (aggregate_metric group_key cost_of)
           @ stats_metric_chart_lines
               ~title:"cost by model (USD):"
               ~format_value:stats_format_money
               (aggregate_metric model_key cost_of)
         in
         let aggregate_req_cost key_of =
           let table = Hashtbl.create 16 in
           List.iter
             (fun json ->
               let key = key_of json in
               let count, cost =
                 Option.value (Hashtbl.find_opt table key)
                   ~default:(0, 0.0)
               in
               Hashtbl.replace table key
                 (count + 1, cost +. cost_of json))
             entries;
           Hashtbl.fold
             (fun name (count, cost) acc -> (name, count, cost) :: acc)
             table []
         in
         let req_cost_lines =
           stats_req_cost_chart_lines
             ~title:
               "requests+cost by provider/group (# requests, o \
                cost):"
             (aggregate_req_cost group_key)
           @ stats_req_cost_chart_lines
               ~title:"requests+cost by model (# requests, o cost):"
               (aggregate_req_cost model_key)
         in
         (if token_lines = [] then []
          else
            token_lines
            @ missing_note
                (fun json ->
                  get_int "inputTokens" json <> None
                  || get_int "outputTokens" json <> None)
                "token usage")
         @ (if cost_lines = [] then []
            else
              cost_lines
              @ missing_note
                  (fun json -> get_float "costUsd" json <> None)
                  "cost")
         @ req_cost_lines)
      @ stats_trend_chart_lines ~total samples
      @ (let metric_samples present value_of =
           let samples, missing =
             List.fold_left
               (fun (samples, missing) json ->
                 if not (present json) then (samples, missing)
                 else
                   match get_float "at" json with
                   | Some at when at > 0.0 ->
                       ((at, value_of json) :: samples, missing)
                   | _ -> (samples, missing + 1))
               ([], 0) entries
           in
           (List.rev samples, missing)
         in
         let token_samples, token_missing =
           metric_samples
             (fun json ->
               get_int "inputTokens" json <> None
               || get_int "outputTokens" json <> None)
             (fun json ->
               float_of_int
                 (max 0
                    (Option.value (get_int "inputTokens" json)
                       ~default:0)
                  + max 0
                      (Option.value (get_int "outputTokens" json)
                         ~default:0)))
         in
         let cost_samples, cost_missing =
           metric_samples
             (fun json -> get_float "costUsd" json <> None)
             (fun json ->
               max 0.0
                 (Option.value (get_float "costUsd" json)
                    ~default:0.0))
         in
         stats_metric_trend_chart_lines
           ~title:"tokens over time (in+out)"
           ~format_value:stats_format_count
           ~missing:token_missing token_samples
         @ stats_metric_trend_chart_lines
             ~title:"cost over time (USD)"
             ~format_value:stats_format_money
             ~missing:cost_missing cost_samples)

let suppress_gateway_start = ref false

let gateway_enabled store =
  match get "gateway" store with
  | Some gateway -> get_bool "enabled" gateway <> Some false
  | None -> true

(* Loopback gateway auth: sync mints a per-install token,
   writes it as the cxu-* apiKey, and the gateway rejects
   requests without it, so other local processes cannot
   spend the key pool. No token in store (never synced)
   keeps the old open behaviour for direct gateway-serve. *)
let gateway_token store =
  match get "gateway" store with
  | Some gateway -> get_string "token" gateway
  | None -> None

let ensure_gateway_token store =
  match gateway_token store with
  | Some token when token <> "" -> (store, token)
  | _ ->
      let token = "cxu-" ^ secure_random_hex 24 in
      let gateway =
        match get "gateway" store with
        | Some (Json.Object _ as json) -> json
        | _ -> Json.Object [ ("enabled", Json.Bool true) ]
      in
      ( set_field "gateway"
          (set_field "token" (Json.String token) gateway)
          store,
        token )

let gateway_state () =
  let path = gateway_state_path () in
  if not (Sys.file_exists path) then None
  else
    match Json.parse (read_file path) with
    | Ok json -> Some json
    | Error _ -> None

let gateway_port () =
  match gateway_state () with
  | Some state -> get_int "port" state
  | None -> None

(* [store] lets a caller that just loaded the store (panel
   open) reuse it for the auth token instead of re-reading
   and re-parsing the whole store file per probe: with a
   large model catalog that parse dominated /cxu-replay
   open time, several times over. *)
let http_get_local ?store port path =
  try
    let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    Unix.setsockopt_float sock Unix.SO_RCVTIMEO 2.0;
    Unix.setsockopt_float sock Unix.SO_SNDTIMEO 2.0;
    Unix.connect sock
      (Unix.ADDR_INET (Unix.inet_addr_of_string "127.0.0.1", port));
    let auth =
      match
        try
          gateway_token
            (match store with
             | Some store -> store
             | None -> load_store ())
        with Failure _ -> None
      with
      | Some token when token <> "" ->
          "Authorization: Bearer " ^ token ^ "\r\n"
      | _ -> ""
    in
    let request =
      "GET " ^ path ^ " HTTP/1.1\r\nHost: 127.0.0.1\r\n" ^ auth
      ^ "Connection: close\r\n\r\n"
    in
    ignore (Unix.write sock (Bytes.of_string request) 0
              (String.length request));
    let buf = Bytes.create 4096 in
    let count = Unix.read sock buf 0 4096 in
    Unix.close sock;
    Bytes.sub_string buf 0 count
  with Unix.Unix_error _ -> ""

let gateway_alive ?store () =
  match gateway_port () with
  | Some port ->
      let reply = http_get_local ?store port "/cxu-replay" in
      if String.length reply >= 12
         && String.sub reply 9 3 = "200"
      then Some port
      else None
  | None -> None

(* Build stamp of a cxu binary: size+mtime. The gateway
   state file records the stamp of the binary that started
   it; ensure_gateway restarts a live gateway whose stamp
   differs from the sibling binary on disk, so upgrading
   the plugin never leaves the old gateway serving stale
   routes/catalogs (207 agy maxMessageTokens: the 206
   gateway stayed alive with the bare model list). *)
let gateway_exe_stamp path =
  try
    let stat = Unix.stat path in
    Printf.sprintf "%d:%d" stat.Unix.st_size
      (int_of_float stat.Unix.st_mtime)
  with Unix.Unix_error _ -> ""

let gateway_sibling () =
  let dir = Filename.dirname Sys.executable_name in
  let plain = Filename.concat dir "cxu" in
  let exe = Filename.concat dir "cxu.exe" in
  if Sys.file_exists exe && not (Sys.file_exists plain) then exe
  else plain

let gateway_stale () =
  let sibling = gateway_sibling () in
  if not (Sys.file_exists sibling) then false
  else
    match gateway_state () with
    | Some state ->
        get_string "exeStamp" state
        <> Some (gateway_exe_stamp sibling)
    | None -> false

let stop_stale_gateway () =
  match gateway_state () with
  | Some state -> (
      match get_int "pid" state with
      | Some pid when pid > 0 && pid <> Unix.getpid () ->
          let verified =
            let cmdline_path =
              Printf.sprintf "/proc/%d/cmdline" pid
            in
            if Sys.file_exists cmdline_path then
              contains_sub (read_file cmdline_path)
                "gateway-serve"
            else gateway_alive () <> None
          in
          if verified then begin
            (try Unix.kill pid Sys.sigterm
             with Unix.Unix_error _ -> ());
            let deadline = Unix.gettimeofday () +. 3.0 in
            while
              gateway_alive () <> None
              && Unix.gettimeofday () < deadline
            do
              Unix.sleepf 0.1
            done;
            (match gateway_state () with
             | Some current
               when get_int "pid" current = Some pid ->
                 (try Sys.remove (gateway_state_path ())
                  with Sys_error _ -> ())
             | _ -> ())
          end
      | _ -> ())
  | None -> ()

let ensure_gateway () =
  match gateway_alive () with
  | Some port when not (gateway_stale ()) -> Ok port
  | _ ->
      (match gateway_alive () with
       | Some _ -> stop_stale_gateway ()
       | None -> ());
      let sibling = gateway_sibling () in
      if not (Sys.file_exists sibling) then
        Error
          ("gateway binary not found next to "
          ^ Sys.executable_name
          ^ "; run: cxu gateway-serve")
      else begin
        mkdir_p (config_dir ());
        let log_fd =
          Unix.openfile (gateway_log_path ())
            [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_APPEND ]
            0o600
        in
        let devnull =
          Unix.openfile devnull_path [ Unix.O_RDONLY ] 0
        in
        ignore
          (Unix.create_process sibling
             [| sibling; "gateway-serve" |]
             devnull log_fd log_fd);
        Unix.close log_fd;
        Unix.close devnull;
        (* overall deadline, not a try count: each probe can
           itself block up to the 2s read timeout, so 25 tries
           could stall the caller (often under the store lock,
           freezing panels) for ~55s *)
        let deadline = Unix.gettimeofday () +. 10.0 in
        let rec wait () =
          match gateway_alive () with
          | Some port -> Ok port
          | None ->
              if Unix.gettimeofday () >= deadline then
                Error
                  ("gateway did not start within 10s; see "
                  ^ gateway_log_path ())
              else begin
                Unix.sleepf 0.2;
                wait ()
              end
        in
        wait ()
      end

(* ---- sync into opencode config ---- *)

let npm_of_protocol = function
  | "openai-response" -> "@ai-sdk/openai"
  | "anthropic" -> "@ai-sdk/anthropic"
  | "gemini" -> "@ai-sdk/google"
  | "mistral" -> "@ai-sdk/mistral"
  | "cohere" -> "@ai-sdk/cohere"
  | _ -> "@ai-sdk/openai-compatible"

(* Length-prefixed so provider "a-b"/group "c" and provider
   "a"/group "b-c" cannot collide on one config entry. *)
let entry_id provider group =
  let provider = provider_id provider in
  Printf.sprintf "cxu-%d-%s-%s" (String.length provider) provider
    (group_id group)

let auto_entry_id provider =
  let provider = provider_id provider in
  Printf.sprintf "cxu-auto-%d-%s" (String.length provider) provider

let pick_key store provider group =
  let keys = group_keys provider group in
  match keys with
  | [] -> (store, "")
  | [ only ] -> (store, only)
  | _ -> (
      match get_string_default "keyMode" "polling" group with
      | "single" -> (store, List.hd keys)
      | "random" ->
          (store, List.nth keys (random_index (List.length keys)))
      | _ ->
          let start =
            cursor_start (entry_id provider group)
              (List.length keys) ~advance:true
          in
          (store, List.nth keys start))

let model_entry group model =
  let mapping =
    match get "modelMapping" group with
    | Some (Json.Array rules) ->
        List.find_map
          (fun rule ->
            if get_string "from" rule = Some model then
              get_string "to" rule
            else None)
          rules
    | _ -> None
  in
  let caps =
    match get "modelCapabilities" group with
    | Some caps -> (
        match get model caps with
        | Some (Json.Object _ as json) -> Some json
        | _ -> None)
    | None -> None
  in
  let cap_int field =
    Option.bind caps (fun caps ->
        match get_int field caps with
        | Some value when value > 0 -> Some value
        | _ -> None)
  in
  let context =
    match get_int "contextWindow" group with
    | Some value when value >= 1024 -> Some value
    | _ -> cap_int "contextWindow"
  in
  let output = cap_int "maxOutputTokens" in
  let efforts =
    match caps with
    | Some caps -> get_strings "reasoningEfforts" caps
    | None -> []
  in
  Json.Object
    ((match mapping with
      | Some upstream -> [ ("id", Json.String upstream) ]
      | None -> [])
    @ [ ("name", Json.String model) ]
    @ (match (context, output) with
       | None, None -> []
       | _ ->
           [
             ( "limit",
               Json.Object
                 ((match context with
                   | Some value -> [ ("context", num_int value) ]
                   | None -> [])
                 @
                 match output with
                 | Some value -> [ ("output", num_int value) ]
                 | None -> []) );
           ])
    @
    if efforts = [] then []
    else
      [
        ( "variants",
          Json.Object
            (List.map
               (fun effort ->
                 ( effort,
                   Json.Object
                     [
                       ( "reasoningEffort",
                         Json.String effort );
                     ] ))
               efforts) );
      ])

(* sync model list: group models plus mapping from/to and
   enabled advanced requestModels, so mapped names are
   selectable in /model even if not fetched *)
let sync_models group =
  let mapping_names =
    match get "modelMapping" group with
    | Some (Json.Array rules) ->
        List.concat_map
          (fun rule ->
            List.filter_map
              (fun field -> get_string field rule)
              [ "from"; "to" ])
          rules
    | _ -> []
  in
  let advanced_names =
    match get "advancedModelMapping" group with
    | Some (Json.Array rules) ->
        List.filter_map
          (fun rule ->
            if get_bool "enabled" rule = Some false then None
            else get_string "requestModel" rule)
          rules
    | _ -> []
  in
  dedup_strings
    (get_strings "models" group @ mapping_names @ advanced_names)

let sync store =
  let path = opencode_config_path () in
  let config =
    if Sys.file_exists path then
      match Json.parse (read_file path) with
      | Ok (Json.Object _ as json) -> Ok json
      | Ok _ -> Error (path ^ " is not a JSON object")
      | Error error ->
          Error
            (path ^ " parse failed: "
            ^ Json.error_to_string error)
    else Ok (Json.Object [])
  in
  match config with
  | Error _ as error -> error
  | Ok config ->
      let existing =
        match get "provider" config with
        | Some (Json.Object fields) -> fields
        | Some _ -> []
        | None -> []
      in
      let provider_field_error =
        match get "provider" config with
        | Some (Json.Object _) | None -> None
        | Some _ ->
            Some
              (path
             ^ ": provider must be a JSON object (refusing to                discard it)")
      in
      let kept =
        List.filter
          (fun (name, _) ->
            not
              (String.length name >= 4
              && String.sub name 0 4 = "cxu-"))
          existing
      in
      let store = ref store in
      let entries = ref [] in
      let warnings = ref [] in
      let gateway =
        if gateway_enabled !store && not !suppress_gateway_start
        then
          match ensure_gateway () with
          | Ok port -> Some port
          | Error message ->
              warnings :=
                ("cxu gateway unavailable (" ^ message
               ^ "); syncing direct baseURLs, rotation only                   on sync")
                :: !warnings;
              None
        else None
      in
      let gateway_key =
        match gateway with
        | Some _ ->
            let store', token = ensure_gateway_token !store in
            store := store';
            token
        | None -> "cxu-gateway"
      in
      List.iter
        (fun provider ->
          List.iter
            (fun group ->
              if group_enabled group && not (group_is_image group)
              then begin
                let models = sync_models group in
                if
                  effective_keys provider group = []
                  && get_string_default "authType" "inherit"
                       group
                     <> "none"
                  && not (is_free_group provider group)
                then
                  warnings :=
                    (entry_id provider group
                     ^ ": no upstream credential (key                         required; authType=none exempts)")
                    :: !warnings;
                if models = [] then
                  warnings :=
                    (entry_id provider group
                   ^ ": no models yet (run /cxu-replay "
                   ^ provider_id provider ^ " " ^ group_id group
                   ^ ")")
                    :: !warnings
                else begin
                  let next_store, key =
                    match gateway with
                    | Some _ -> (!store, gateway_key)
                    | None -> pick_key !store provider group
                  in
                  store := next_store;
                  let protocol =
                    get_string_default "responseProtocol"
                      "openai-response" group
                  in
                  let base =
                    match gateway with
                    | Some port ->
                        Printf.sprintf
                          "http://127.0.0.1:%d/cxu/%s/%s" port
                          (uri_encode_component
                             (provider_id provider))
                          (uri_encode_component (group_id group))
                    | None ->
                        (* direct sync: override is the
                           complete endpoint path template;
                           the SDK appends its own endpoint
                           suffix to baseURL, so strip a known
                           trailing endpoint segment (and any
                           {model} segment) back to the prefix
                           the template implies *)
                        (match
                           get_string "endpointPathOverride"
                             group
                         with
                         | Some path when path <> "" ->
                             let path =
                               expand_endpoint_template path
                                 (match models with
                                  | first :: _ -> first
                                  | [] -> "")
                             in
                             let strip_suffix suffix text =
                               if
                                 Filename.check_suffix text suffix
                               then
                                 String.sub text 0
                                   (String.length text
                                    - String.length suffix)
                               else text
                             in
                             let path =
                               List.fold_left
                                 (fun acc suffix ->
                                   strip_suffix suffix acc)
                                 path
                                 [
                                   "/chat/completions";
                                   "/responses";
                                   "/messages";
                                   ":generateContent";
                                   ":streamGenerateContent";
                                 ]
                             in
                             let path =
                               (* drop a trailing /<model>
                                  segment left by {model} *)
                               match models with
                               | first :: _
                                 when Filename.check_suffix path
                                        ("/"
                                        ^ uri_encode_component
                                            first) ->
                                   String.sub path 0
                                     (String.length path
                                      - String.length first - 1)
                               | _ -> path
                             in
                             join_relay_endpoint
                               (group_base_url provider group)
                               path
                         | _ -> group_base_url provider group)
                  in
                  let headers =
                    if
                      get_bool "claudeCodeHeadersEnabled" group
                      = Some true
                    then
                      [
                        ( "headers",
                          Json.Object
                            [
                              ( "User-Agent",
                                Json.String
                                  ("claude-cli/"
                                  ^ get_string_default
                                      "claudeCodeVersion" "2.1.223"
                                      group
                                  ^ " (external, cli)") );
                            ] );
                      ]
                    else []
                  in
                  entries :=
                    ( entry_id provider group,
                      Json.Object
                        [
                          ( "npm",
                            Json.String (npm_of_protocol protocol)
                          );
                          ( "name",
                            Json.String
                              (get_string_default "name" ""
                                 provider
                              ^ " / "
                              ^ get_string_default "name" "" group)
                          );
                          ( "options",
                            Json.Object
                              ([
                                 ("baseURL", Json.String base);
                               ]
                              @ (if key = "" then []
                                 else
                                   [
                                     ( "apiKey",
                                       Json.String key );
                                   ])
                              @ headers) );
                          ( "models",
                            Json.Object
                              (List.map
                                 (fun model ->
                                   (model, model_entry group model))
                                 models) );
                        ] )
                    :: !entries
                end
              end)
            (groups_of provider))
        (active_providers !store);
      (* provider-wide auto entry: priority/weight routing
         across the provider's enabled groups per request *)
      (match gateway with
       | Some port ->
           List.iter
             (fun provider ->
               let enabled =
                 List.filter
                   (fun group ->
                     group_enabled group
                     && not (group_is_image group)
                     (* auto entry speaks openai chat only:
                        other-protocol groups cannot serve it *)
                     && group_protocol group = "openai"
                     && get_strings "models" group <> [])
                   (groups_of provider)
               in
               if List.length enabled >= 2 then begin
                 let models =
                   List.concat_map
                     (fun group -> get_strings "models" group)
                     enabled
                   |> List.sort_uniq String.compare
                 in
                 entries :=
                   ( auto_entry_id provider,
                     Json.Object
                       [
                         ( "npm",
                           Json.String "@ai-sdk/openai-compatible"
                         );
                         ( "name",
                           Json.String
                             (get_string_default "name" "" provider
                             ^ " / auto (priority/weight)") );
                         ( "options",
                           Json.Object
                             [
                               ( "baseURL",
                                 Json.String
                                   (Printf.sprintf
                                      "http://127.0.0.1:%d/cxu/%s/auto"
                                      port
                                      (uri_encode_component
                                         (provider_id provider)))
                               );
                               ( "apiKey",
                                 Json.String gateway_key );
                             ] );
                         ( "models",
                           Json.Object
                             (List.map
                                (fun model ->
                                  ( model,
                                    Json.Object
                                      [
                                        ( "name",
                                          Json.String model );
                                      ] ))
                                models) );
                       ] )
                   :: !entries
               end)
             (active_providers !store)
       | None -> ());
      let entry_ids = List.map fst !entries in
      let collision =
        List.find_opt
          (fun id ->
            List.length (List.filter (fun other -> other = id) entry_ids)
            > 1)
          entry_ids
      in
      match (provider_field_error, collision) with
      | Some message, _ -> Error message
      | _, Some id ->
          Error
            ("cxu sync: provider entry id collision: " ^ id
           ^ " (rename a provider/group; ids like a-b/c and              a/b-c, or a group named auto, collide)")
      | None, None ->
          let config =
            set_field "provider"
              (Json.Object (kept @ List.rev !entries))
              config
          in
          (* drop a dangling cxu-* active-model reference *)
          let config =
            match get_string "model" config with
            | Some model
              when String.length model > 4
                   && String.sub model 0 4 = "cxu-" -> (
                match String.index_opt model '/' with
                | Some slash ->
                    let entry = String.sub model 0 slash in
                    if List.mem entry entry_ids then config
                    else remove_field "model" config
                | None -> config)
            | _ -> config
          in
          write_file ~perm:0o600 path
            (Json.to_string_pretty config ^ "\n");
          save_store !store;
          Ok (List.rev entry_ids, List.rev !warnings)

(* Synced cxu-* entries point at a gateway port that is
   random per start, so a dead gateway (host restart, the
   gateway process killed while the host kept running, or
   a corrupt store repaired after the gateway died) leaves
   cxu models spinning on connection-refused retries.
   Ensure-and-sync restarts the gateway and rewrites
   baseURLs to the new port; config hot-reload picks it up
   in the same session. No active relays / gateway
   disabled / gateway already alive: zero writes (the
   checks run before the store lock is taken, so not even
   the lock file is touched). Returns the sync warnings,
   or the failure, so a panel can surface it instead of
   looking healthy over a dead port. *)
(* Returns (result, synced): [synced] tells a panel that
   the store was rewritten, so a store it loaded before the
   heal must not be reused for the listing. [store] is a
   just-loaded store to reuse for the pre-lock check. *)
let ensure_gateway_and_sync_status ?store () =
  let needed store =
    active_providers store <> []
    && gateway_enabled store
    && (gateway_alive ~store () = None || gateway_stale ())
  in
  try
    if not (Sys.file_exists (store_path ())) then (Ok [], false)
    else if
      not
        (needed
           (match store with
            | Some store -> store
            | None -> load_store ()))
    then (Ok [], false)
    else
      with_store_lock (fun () ->
          (* recheck under the lock: a panel sync may have
             started the gateway while we waited *)
          let store = load_store () in
          if not (needed store) then (Ok [], false)
          else
            match sync store with
            | Ok (_entries, warnings) -> (Ok warnings, true)
            | Error _ as error -> (error, true))
  with
  | Failure message -> (Error message, false)
  | exn -> (Error (Printexc.to_string exn), false)

let ensure_gateway_and_sync ?store () =
  fst (ensure_gateway_and_sync_status ?store ())

(* Plugin load: heal a gateway that died with the previous
   host, in the background (server.ml). Failures stay
   silent here; opening /cxu-replay retries and reports. *)
let ensure_gateway_on_startup () =
  ignore (ensure_gateway_and_sync ())

let unsync () =
  let path = opencode_config_path () in
  if not (Sys.file_exists path) then Ok []
  else
    match Json.parse (read_file path) with
    | Ok (Json.Object _ as config) -> (
        match get "provider" config with
        | Some (Json.Object _) | None ->
            let existing =
              match get "provider" config with
              | Some (Json.Object fields) -> fields
              | _ -> []
            in
            let removed, kept =
              List.partition
                (fun (name, _) ->
                  String.length name >= 4
                  && String.sub name 0 4 = "cxu-")
                existing
            in
            let config =
              set_field "provider" (Json.Object kept) config
            in
            let config =
              match get_string "model" config with
              | Some model
                when String.length model > 4
                     && String.sub model 0 4 = "cxu-" ->
                  remove_field "model" config
              | _ -> config
            in
            write_file ~perm:0o600 path
              (Json.to_string_pretty config ^ "\n");
            Ok (List.map fst removed)
        | Some _ ->
            Error
              (path
             ^ ": provider must be a JSON object (refusing to                discard it)"))
    | Ok _ -> Error (path ^ " is not a JSON object")
    | Error error ->
        Error
          (path ^ " parse failed: " ^ Json.error_to_string error)

(* ---- gateway server ---- *)

let gateway_mutex = Mutex.create ()
let rate_windows : (string, float list) Hashtbl.t =
  Hashtbl.create 16

(* Normalized token usage (tokenUsage.ts): input is
   inclusive of cache read/write, output inclusive of
   reasoning. *)
type token_usage = {
  input_tokens : int;
  cached_input_tokens : int;
  cache_write_input_tokens : int;
  output_tokens : int;
  reasoning_output_tokens : int;
}

(* One line per client request (not per attempt): the final
   status is the upstream status before statusCodeMapping,
   [ms] is the measured wall time of the whole request.
   Rotates to <path>.1 past CXU_STATS_MAX_BYTES (5MB). *)
let log_request ~provider_id ~group_id ~model ~key ~status ~started
    ~ratio ~attempts ?usage ?cost () =
  let entry =
    Json.Object
      ([
         ("at", num_int (now_ms ()));
         ("provider", Json.String provider_id);
         ("group", Json.String group_id);
         ("model", Json.String model);
         ("key", Json.String (mask_key key));
         ("status", num_int status);
         ( "ms",
           num_int
             (int_of_float
                ((Unix.gettimeofday () -. started) *. 1000.)) );
         ("ratio", num_float ratio);
         ("attempts", num_int attempts);
       ]
      @ (match usage with
         | Some usage ->
             [
               ("inputTokens", num_int usage.input_tokens);
               ( "cachedInputTokens",
                 num_int usage.cached_input_tokens );
               ( "cacheWriteInputTokens",
                 num_int usage.cache_write_input_tokens );
               ("outputTokens", num_int usage.output_tokens);
             ]
         | None -> [])
      @
      match cost with
      | Some cost -> [ ("costUsd", num_float cost) ]
      | None -> [])
  in
  Mutex.lock gateway_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock gateway_mutex)
    (fun () ->
      try
        let path = stats_path () in
        let limit =
          match Sys.getenv_opt "CXU_STATS_MAX_BYTES" with
          | Some text ->
              Option.value (int_of_string_opt text)
                ~default:5000000
          | None -> 5000000
        in
        (try
           let size = (Unix.stat path).Unix.st_size in
           if limit > 0 && size >= limit then
             Unix.rename path (path ^ ".1")
         with Unix.Unix_error _ -> ());
        let oc =
          open_out_gen
            [ Open_wronly; Open_creat; Open_append ]
            0o600 path
        in
        Fun.protect
          ~finally:(fun () -> close_out_noerr oc)
          (fun () -> output_string oc (Json.to_string entry ^ "\n"))
      with Sys_error _ | Unix.Unix_error _ -> ())

(* Request head: capped size and overall deadline. The
   per-read SO_RCVTIMEO alone lets a trickling client hold a
   gateway thread (and an ever-growing buffer) forever. *)
let read_until sock marker =
  let buf = Buffer.create 8192 in
  let chunk = Bytes.create 4096 in
  let deadline = Unix.gettimeofday () +. 30.0 in
  let rec loop () =
    if Buffer.length buf > 65536 then
      raise (Failure "cxu gateway: request head too large");
    if Unix.gettimeofday () > deadline then
      raise (Failure "cxu gateway: request head timed out");
    let text = Buffer.contents buf in
    match
      let rec find i =
        if i + String.length marker > String.length text then None
        else if String.sub text i (String.length marker) = marker
        then Some i
        else find (i + 1)
      in
      find 0
    with
    | Some index ->
        ( String.sub text 0 index,
          String.sub text
            (index + String.length marker)
            (String.length text - index - String.length marker) )
    | None ->
        let count = Unix.read sock chunk 0 4096 in
        if count = 0 then (Buffer.contents buf, "")
        else begin
          Buffer.add_subbytes buf chunk 0 count;
          loop ()
        end
  in
  loop ()

let read_exact sock initial count =
  let buf = Buffer.create (max count 1) in
  Buffer.add_string buf initial;
  let chunk = Bytes.create 16384 in
  while Buffer.length buf < count do
    let got =
      Unix.read sock chunk 0
        (min 16384 (count - Buffer.length buf))
    in
    if got = 0 then raise End_of_file;
    Buffer.add_subbytes buf chunk 0 got
  done;
  Buffer.contents buf

let read_chunked sock initial =
  let pending = ref initial in
  let buf = Buffer.create 8192 in
  let total = ref 0 in
  let fill () =
    let chunk = Bytes.create 16384 in
    let got = Unix.read sock chunk 0 16384 in
    if got = 0 then raise End_of_file;
    pending := !pending ^ Bytes.sub_string chunk 0 got
  in
  let line () =
    let rec find () =
      match String.index_opt !pending '\n' with
      | Some index ->
          let text = String.sub !pending 0 index in
          pending :=
            String.sub !pending (index + 1)
              (String.length !pending - index - 1);
          String.trim text
      | None ->
          if String.length !pending > 8192 then
            raise (Failure "cxu gateway: chunk size line too long");
          fill ();
          find ()
    in
    find ()
  in
  let rec loop () =
    let size_text = line () in
    let size =
      int_of_string_opt
        ("0x"
        ^ (match String.split_on_char ';' size_text with
           | first :: _ -> String.trim first
           | [] -> "0"))
      |> Option.value ~default:0
    in
    if size > 0 then begin
      total := !total + size;
      if !total > 67108864 then
        raise (Failure "cxu gateway: request body too large");
      while String.length !pending < size + 2 do
        fill ()
      done;
      Buffer.add_string buf (String.sub !pending 0 size);
      pending :=
        String.sub !pending (size + 2)
          (String.length !pending - size - 2);
      loop ()
    end
  in
  loop ();
  Buffer.contents buf

let write_all_bytes sock bytes offset length =
  let rec loop sent_total =
    if sent_total < length then begin
      let sent =
        Unix.write sock bytes (offset + sent_total)
          (length - sent_total)
      in
      (* a 0 return would spin this loop forever *)
      if sent = 0 then
        raise (Unix.Unix_error (Unix.EPIPE, "cxu write", ""));
      loop (sent_total + sent)
    end
  in
  loop 0

let send_all sock text =
  write_all_bytes sock (Bytes.of_string text) 0
    (String.length text)

let send_json sock status body =
  send_all sock
    (Printf.sprintf
       "HTTP/1.1 %d Error\r\nContent-Type: application/json\r\n\
        Content-Length: %d\r\nConnection: close\r\n\r\n%s"
       status (String.length body) body)

let error_body message =
  Json.to_string
    (Json.Object
       [
         ( "error",
           Json.Object
             [
               ("message", Json.String message);
               ("type", Json.String "cxu_gateway_error");
             ] );
       ])

let error_body_code message code =
  Json.to_string
    (Json.Object
       [
         ( "error",
           Json.Object
             [
               ("message", Json.String message);
               ("type", Json.String "cxu_gateway_error");
               ("code", Json.String code);
             ] );
         ("code", Json.String code);
       ])

let header_value headers name =
  List.find_map
    (fun (key, value) ->
      if String.lowercase_ascii key = name then Some value
      else None)
    headers

let parse_headers lines =
  List.filter_map
    (fun line ->
      match String.index_opt line ':' with
      | Some index ->
          Some
            ( String.trim (String.sub line 0 index),
              String.trim
                (String.sub line (index + 1)
                   (String.length line - index - 1)) )
      | None -> None)
    lines

let dedup_headers headers =
  List.fold_left
    (fun acc (name, value) ->
      List.filter
        (fun (other, _) ->
          String.lowercase_ascii other
          <> String.lowercase_ascii name)
        acc
      @ [ (name, value) ])
    [] headers

(* upstreamHeaders auth (relayProtocolGateway.ts): bearer
   for bearer/inherit/openai protocols; anthropic and
   google add their native header ON TOP of Authorization
   (dual headers), authType=none sends nothing. The google
   query key is gemini-only and URL-encoded; other
   protocols fall back to the x-goog-api-key header.
   Cline/freebuff local tokens carry their client identity
   headers even when authType=none (the token only exists
   because the local client logged in). *)
let auth_headers provider group key =
  let protocol = group_protocol group in
  let auth_type =
    get_string_default "authType" "inherit" group
  in
  if key = "" then ([], None)
  else if is_freebuff_group provider group then
    ( [
        ("Authorization", "Bearer " ^ key);
        ("x-codebuff-api-key", key);
      ],
      None )
  else if auth_type = "none" then ([], None)
  else if auth_type = "google_query_key" && protocol = "gemini"
  then ([], Some key)
  else
    let key =
      if is_cline_group provider group then format_cline_token key
      else key
    in
    let bearer = [ ("Authorization", "Bearer " ^ key) ] in
    let headers =
      if
        auth_type = "bearer" || auth_type = "inherit"
        || protocol = "openai" || protocol = "openai-response"
      then bearer
      else []
    in
    let headers =
      if
        auth_type = "anthropic"
        || (auth_type = "inherit" && protocol = "anthropic")
      then
        headers
        @ [
            ("x-api-key", key);
            ("anthropic-version", "2023-06-01");
            ("Authorization", "Bearer " ^ key);
          ]
      else headers
    in
    let headers =
      if
        auth_type = "google_api_key"
        || auth_type = "google_query_key"
        || (auth_type = "inherit" && protocol = "gemini")
      then
        headers
        @ [
            ("x-goog-api-key", key);
            ("Authorization", "Bearer " ^ key);
          ]
      else headers
    in
    let headers =
      if is_cline_group provider group then
        headers
        @ [
            ("User-Agent", "Cline/4.1.16");
            ("HTTP-Referer", "https://cline.bot");
            ("X-Title", "Cline");
            ("X-CLIENT-TYPE", "vscode");
            ("X-CLIENT-VERSION", "4.1.16");
            ("X-CORE-VERSION", "4.1.16");
            ( "X-PLATFORM",
              if Sys.os_type = "Win32" then "win32" else "linux" );
            ("X-IS-MULTIROOT", "false");
          ]
      else headers
    in
    (dedup_headers headers, None)

let rewrite_model body upstream_model =
  match Json.parse body with
  | Ok (Json.Object _ as json) ->
      Json.to_string
        (set_field "model" (Json.String upstream_model) json)
  | _ -> body

(* normalizeResponsesToolPairing (reference
   relayProtocolGateway): strict Responses upstreams close a
   function_call group at the first non-tool item and then
   reject with 400 Missing function_call_output when that
   call's output appears later; an interrupted turn can also
   leave a call with no output at all. Reorder the input so
   each call group is immediately followed by its outputs:
   intervening items are deferred until the group closes,
   and calls that were never answered get a placeholder
   output right after the group. *)
let synthetic_tool_result =
  "[No result was returned for this tool call before the \
   turn ended.]"

let normalize_responses_tool_pairing input =
  let item_type item = get_string "type" item in
  let item_call_id item =
    match get_string "call_id" item with
    | Some id when id <> "" -> Some id
    | _ -> None
  in
  let is_call item =
    match item_type item with
    | Some ("function_call" | "custom_tool_call") -> true
    | _ -> false
  in
  let is_output item =
    match item_type item with
    | Some ("function_call_output" | "custom_tool_call_output") ->
        true
    | _ -> false
  in
  if not (List.exists is_call input) then input
  else begin
    let remaining = Hashtbl.create 16 in
    List.iter
      (fun item ->
        if is_output item then
          match item_call_id item with
          | Some id ->
              let count =
                Option.value (Hashtbl.find_opt remaining id)
                  ~default:0
              in
              Hashtbl.replace remaining id (count + 1)
          | None -> ())
      input;
    let result = ref [] in
    let deferred = ref [] in
    let pending = ref [] in
    let emit item = result := item :: !result in
    let flush_deferred () =
      List.iter emit (List.rev !deferred);
      deferred := []
    in
    let emit_placeholder (id, output_type) =
      emit
        (Json.Object
           [
             ("type", Json.String output_type);
             ("call_id", Json.String id);
             ("output", Json.String synthetic_tool_result);
           ])
    in
    let drop_pending id =
      let rec go = function
        | [] -> []
        | (entry_id, _) :: rest when entry_id = id -> rest
        | entry :: rest -> entry :: go rest
      in
      pending := go !pending
    in
    List.iter
      (fun item ->
        if is_call item then begin
          emit item;
          match item_call_id item with
          | Some id ->
              let output_type =
                if item_type item = Some "custom_tool_call" then
                  "custom_tool_call_output"
                else "function_call_output"
              in
              pending := !pending @ [ (id, output_type) ]
          | None -> ()
        end
        else if is_output item then begin
          (match item_call_id item with
           | Some id ->
               let count =
                 Option.value (Hashtbl.find_opt remaining id)
                   ~default:0
               in
               Hashtbl.replace remaining id (max 0 (count - 1));
               drop_pending id
           | None -> ());
          emit item;
          if !pending = [] then flush_deferred ()
        end
        else if !pending = [] then emit item
        else begin
          let unanswered =
            List.filter
              (fun (id, _) ->
                Option.value (Hashtbl.find_opt remaining id)
                  ~default:0
                <= 0)
              !pending
          in
          List.iter
            (fun entry ->
              emit_placeholder entry;
              drop_pending (fst entry))
            unanswered;
          if !pending = [] then begin
            flush_deferred ();
            emit item
          end
          else deferred := item :: !deferred
        end)
      input;
    List.iter emit_placeholder !pending;
    flush_deferred ();
    List.rev !result
  end

(* Namespace tool compatibility (reference
   relayProtocolGateway prepareResponsesRequestForRelay /
   buildRelayToolCompatibility / flattenResponsesTools /
   restoreRelayToolNamespaces): strict Responses upstreams
   do not accept namespace tool groups, so a forwarded
   request flattens each group into its member tools under
   transport names -- the plain member name when it is
   unique across all seeds, namespace__name when the same
   member name appears in more than one seed, with __2,
   __3, ... suffixes on transport-name collisions in seed
   insertion order. Input function/custom tool calls and
   tool_choice are rewritten to the transport name with
   their namespace field deleted, and replies restore
   name + namespace from the compatibility built out of
   the forwarded request. Empty strings are falsy in the
   reference and never resolve as a name or namespace. *)
type relay_tool_identity = {
  rt_name : string;
  rt_namespace : string option;
  rt_transport : string;
}

type relay_tool_compatibility = {
  rt_identities : relay_tool_identity list;
}

let empty_relay_tool_compatibility = { rt_identities = [] }

let truthy_string = function
  | Some value when value <> "" -> Some value
  | _ -> None

(* Order-preserving field write, mirroring JS spread /
   assignment: an existing key keeps its position, a new
   key is appended. *)
let replace_field name value = function
  | Json.Object fields ->
      if List.exists (fun (key, _) -> key = name) fields then
        Json.Object
          (List.map
             (fun (key, entry) ->
               if key = name then (key, value) else (key, entry))
             fields)
      else Json.Object (fields @ [ (name, value) ])
  | other -> other

(* responsesToolName: name, else function.name; a present
   but empty/non-string name only falls through when it is
   not a string at all (JS ??), and the empty string then
   fails the truthiness checks at the call sites. *)
let responses_tool_name tool =
  match get_string "name" tool with
  | Some _ as name -> name
  | None -> (
      match get "function" tool with
      | Some fn -> get_string "name" fn
      | None -> None)

(* Namespace group name: name, else namespace field. *)
let responses_namespace_name tool =
  match get_string "name" tool with
  | Some _ as name -> name
  | None -> get_string "namespace" tool

(* responsesRequestTools: top-level tools plus the tools
   of every input additional_tools item, in order. *)
let responses_request_tools record =
  let tools =
    match get "tools" record with
    | Some (Json.Array tools) -> tools
    | _ -> []
  in
  match get "input" record with
  | Some (Json.Array input) ->
      tools
      @ List.concat_map
          (fun item ->
            if
              get_string "type" item = Some "additional_tools"
            then
              match get "tools" item with
              | Some (Json.Array tools) -> tools
              | _ -> []
            else [])
          input
  | _ -> tools

let build_relay_tool_compatibility tools =
  (* Seeds keyed by (namespace, name); re-seeding an
     existing key keeps its original insertion position,
     like a JS Map. *)
  let seeds = ref [] in
  let seed namespace name =
    if
      not
        (List.exists
           (fun (seed_namespace, seed_name) ->
             seed_namespace = namespace && seed_name = name)
           !seeds)
    then seeds := !seeds @ [ (namespace, name) ]
  in
  List.iter
    (fun tool ->
      if get_string "type" tool = Some "namespace" then begin
        match
          ( truthy_string (responses_namespace_name tool),
            get "tools" tool )
        with
        | Some namespace, Some (Json.Array members) ->
            List.iter
              (fun member ->
                match
                  truthy_string (responses_tool_name member)
                with
                | Some name -> seed (Some namespace) name
                | None -> ())
              members
        | _ -> ()
      end
      else
        match truthy_string (responses_tool_name tool) with
        | Some name -> seed None name
        | None -> ())
    tools;
  let name_count name =
    List.length
      (List.filter (fun (_, seed_name) -> seed_name = name) !seeds)
  in
  let used = ref [] in
  (* Fold, not map: transport names are claimed in seed
     insertion order, and List.map evaluation order is
     unspecified. *)
  let identities =
    List.rev
      (List.fold_left
         (fun identities (namespace, name) ->
           let base =
             match namespace with
             | Some namespace when name_count name > 1 ->
                 namespace ^ "__" ^ name
             | _ -> name
           in
           let rec claim transport suffix =
             if List.mem transport !used then
               claim
                 (base ^ "__" ^ string_of_int suffix)
                 (suffix + 1)
             else transport
           in
           let transport = claim base 2 in
           used := transport :: !used;
           {
             rt_name = name;
             rt_namespace = namespace;
             rt_transport = transport;
           }
           :: identities)
         [] !seeds)
  in
  { rt_identities = identities }

(* resolveRelayToolIdentity: with a (truthy) namespace,
   exact source match only; without one, transport name
   first, then a unique namespaced response name. *)
let resolve_relay_tool_identity name namespace compatibility =
  match truthy_string namespace with
  | Some namespace ->
      List.find_opt
        (fun identity ->
          identity.rt_namespace = Some namespace
          && identity.rt_name = name)
        compatibility.rt_identities
  | None -> (
      match
        List.find_opt
          (fun identity -> identity.rt_transport = name)
          compatibility.rt_identities
      with
      | Some _ as identity -> identity
      | None -> (
          match
            List.filter
              (fun identity ->
                identity.rt_namespace <> None
                && identity.rt_name = name)
              compatibility.rt_identities
          with
          | [ identity ] -> Some identity
          | _ -> None))

(* rewriteResponsesToolName: a function object carries
   the transport name, otherwise the top-level name. *)
let rewrite_responses_tool_name tool name =
  match get "function" tool with
  | Some (Json.Object _ as fn) ->
      replace_field "function"
        (replace_field "name" (Json.String name) fn)
        tool
  | _ -> replace_field "name" (Json.String name) tool

(* flattenResponsesTools: non-namespace tools pass
   through unchanged; namespace groups without a name or
   a tools array, and members without a resolvable
   identity, are dropped. *)
let flatten_responses_tools tools compatibility =
  List.concat_map
    (fun tool ->
      if get_string "type" tool <> Some "namespace" then [ tool ]
      else
        match
          ( truthy_string (responses_namespace_name tool),
            get "tools" tool )
        with
        | Some namespace, Some (Json.Array members) ->
            List.filter_map
              (fun member ->
                match
                  truthy_string (responses_tool_name member)
                with
                | None -> None
                | Some name -> (
                    match
                      List.find_opt
                        (fun identity ->
                          identity.rt_namespace = Some namespace
                          && identity.rt_name = name)
                        compatibility.rt_identities
                    with
                    | Some identity ->
                        Some
                          (rewrite_responses_tool_name member
                             identity.rt_transport)
                    | None -> None))
              members
        | _ -> [])
    tools

(* prepareResponsesInputItem *)
let prepare_responses_input_item item compatibility =
  match item with
  | Json.Object [] -> item
  | Json.Object _ -> (
      match get_string "type" item with
      | Some "additional_tools" -> (
          match get "tools" item with
          | Some (Json.Array tools) ->
              replace_field "tools"
                (Json.Array
                   (flatten_responses_tools tools compatibility))
                item
          | _ -> item)
      | Some ("function_call" | "custom_tool_call") -> (
          match truthy_string (get_string "name" item) with
          | None -> item
          | Some name -> (
              match
                resolve_relay_tool_identity name
                  (get_string "namespace" item)
                  compatibility
              with
              | None -> item
              | Some identity ->
                  remove_field "namespace"
                    (replace_field "name"
                       (Json.String identity.rt_transport)
                       item)))
      | _ -> item)
  | _ -> item

(* prepareResponsesToolChoice *)
let prepare_responses_tool_choice choice compatibility =
  let name =
    match get_string "name" choice with
    | Some _ as name -> name
    | None -> (
        match get "function" choice with
        | Some fn -> get_string "name" fn
        | None -> None)
  in
  match truthy_string name with
  | None -> choice
  | Some name -> (
      match
        resolve_relay_tool_identity name
          (get_string "namespace" choice)
          compatibility
      with
      | None -> choice
      | Some identity ->
          let prepared =
            if get_string "name" choice <> None then
              replace_field "name"
                (Json.String identity.rt_transport)
                choice
            else choice
          in
          let prepared =
            match get "function" prepared with
            | Some (Json.Object _ as fn) ->
                replace_field "function"
                  (replace_field "name"
                     (Json.String identity.rt_transport)
                     fn)
                  prepared
            | _ -> prepared
          in
          remove_field "namespace" prepared)

(* prepareResponsesRequestForRelay, with the tool-pairing
   normalization still applied after input-item
   preparation. Returns the forwarded body and the
   compatibility replies are restored with; a request
   with no namespace tools and no rewrites (and no
   pairing change) passes through byte-identical. *)
let normalize_responses_body body =
  match Json.parse body with
  | Ok (Json.Object _ as json) ->
      let compatibility =
        build_relay_tool_compatibility
          (responses_request_tools json)
      in
      let prepared =
        match get "tools" json with
        | Some (Json.Array tools) ->
            replace_field "tools"
              (Json.Array
                 (flatten_responses_tools tools compatibility))
              json
        | _ -> json
      in
      let prepared =
        match get "input" prepared with
        | Some (Json.Array input) ->
            replace_field "input"
              (Json.Array
                 (normalize_responses_tool_pairing
                    (List.map
                       (fun item ->
                         prepare_responses_input_item item
                           compatibility)
                       input)))
              prepared
        | _ -> prepared
      in
      let prepared =
        match get "tool_choice" prepared with
        | Some (Json.Object _ as choice) ->
            replace_field "tool_choice"
              (prepare_responses_tool_choice choice compatibility)
              prepared
        | _ -> prepared
      in
      ( (if prepared = json then body
         else Json.to_string prepared),
        compatibility )
  | _ -> (body, empty_relay_tool_compatibility)

(* restoreRelayToolNamespaces: recursive; function/custom
   tool call names first get the reference sa_vm_run /
   mcp__sa_vm__ / mcp__sa-vm__ / __<name> suffix fixups
   (first transport name in seed order wins), then, when
   no namespace string is already present, a resolved
   namespaced identity restores name + namespace. *)
let rec restore_relay_tool_namespaces compatibility = function
  | Json.Array items ->
      Json.Array
        (List.map
           (restore_relay_tool_namespaces compatibility)
           items)
  | Json.Object fields ->
      let restored =
        Json.Object
          (List.map
             (fun (key, entry) ->
               ( key,
                 restore_relay_tool_namespaces compatibility
                   entry ))
             fields)
      in
      (match get_string "type" restored with
       | Some ("function_call" | "custom_tool_call") -> (
           match truthy_string (get_string "name" restored) with
           | None -> restored
           | Some name ->
               let ends_with text suffix =
                 let text_len = String.length text in
                 let suffix_len = String.length suffix in
                 text_len >= suffix_len
                 && String.sub text (text_len - suffix_len)
                      suffix_len
                    = suffix
               in
               let fixed =
                 if name = "sa_vm_run" then
                   match
                     List.find_opt
                       (fun identity ->
                         identity.rt_transport
                         = "mcp__sa_vm__sa_vm_run"
                         || identity.rt_transport
                            = "mcp__sa-vm__sa_vm_run")
                       compatibility.rt_identities
                   with
                   | Some identity -> identity.rt_transport
                   | None -> name
                 else if
                   List.exists
                     (fun identity ->
                       identity.rt_transport = name)
                     compatibility.rt_identities
                 then name
                 else
                   match
                     List.find_opt
                       (fun identity ->
                         identity.rt_transport
                         = "mcp__sa_vm__" ^ name
                         || identity.rt_transport
                            = "mcp__sa-vm__" ^ name
                         || ends_with identity.rt_transport
                              ("__" ^ name))
                       compatibility.rt_identities
                   with
                   | Some identity -> identity.rt_transport
                   | None -> name
               in
               let restored =
                 if fixed = name then restored
                 else
                   replace_field "name" (Json.String fixed)
                     restored
               in
               if get_string "namespace" restored <> None then
                 restored
               else
                 match
                   resolve_relay_tool_identity fixed None
                     compatibility
                 with
                 | Some
                     {
                       rt_name;
                       rt_namespace = Some namespace;
                       _;
                     } ->
                     replace_field "namespace"
                       (Json.String namespace)
                       (replace_field "name"
                          (Json.String rt_name) restored)
                 | _ -> restored)
       | _ -> restored)
  | other -> other

(* normalizeCustomToolInputs / unwrapCustomToolInput
   (reference relayProtocolGateway): some upstreams wrap a
   custom tool's free-form input as a JSON object with a
   single string "input" field; clients expect the raw
   string back. Applied recursively to Responses response
   payloads (custom_tool_call items and
   response.custom_tool_call_input.done events). Input that
   is not a single-field object is genuinely free-form and
   kept unchanged. *)
let unwrap_custom_tool_input value =
  let trimmed = String.trim value in
  let len = String.length trimmed in
  if len < 2 || trimmed.[0] <> '{' || trimmed.[len - 1] <> '}'
  then value
  else
    match Json.parse trimmed with
    | Ok (Json.Object [ ("input", Json.String inner) ]) -> inner
    | _ -> value

let rec normalize_custom_tool_inputs = function
  | Json.Array items ->
      Json.Array (List.map normalize_custom_tool_inputs items)
  | Json.Object fields ->
      let json =
        Json.Object
          (List.map
             (fun (key, entry) ->
               (key, normalize_custom_tool_inputs entry))
             fields)
      in
      (match get_string "type" json with
       | Some
           ("custom_tool_call"
           | "response.custom_tool_call_input.done") -> (
           match get_string "input" json with
           | Some input ->
               set_field "input"
                 (Json.String (unwrap_custom_tool_input input))
                 json
           | None -> json)
       | _ -> json)
  | other -> other

(* normalizeRelayResponsePayload: custom-tool input
   unwrapping first, then namespace restore with the
   compatibility built from the forwarded request.
   Unchanged payloads pass through byte-identical. *)
let normalize_custom_tool_body compatibility body =
  match Json.parse body with
  | Ok json ->
      let normalized =
        restore_relay_tool_namespaces compatibility
          (normalize_custom_tool_inputs json)
      in
      if normalized = json then body
      else Json.to_string normalized
  | Error _ -> body

(* One SSE line (without its newline): only data: payloads
   are normalized; [DONE], comments and other fields pass
   through untouched. *)
let normalize_custom_tool_sse_line compatibility line =
  let len = String.length line in
  let body, suffix =
    if len > 0 && line.[len - 1] = '\r' then
      (String.sub line 0 (len - 1), "\r")
    else (line, "")
  in
  if String.length body >= 5 && String.sub body 0 5 = "data:"
  then
    let payload =
      String.trim
        (String.sub body 5 (String.length body - 5))
    in
    if payload = "" || payload = "[DONE]" then line
    else
      let normalized =
        normalize_custom_tool_body compatibility payload
      in
      if normalized = payload then line
      else "data: " ^ normalized ^ suffix
  else line

(* Incomplete tool-arguments stream detection
   (classifyRemoteTurnError / incompleteToolArguments): a
   stream that ends while tool arguments are still open
   must surface an explicit error instead of closing
   cleanly, so the client never executes a truncated
   write and never replays the request automatically.
   [open_items] holds one key per tool call whose argument
   deltas started but never completed; [terminal] records
   a formal completion event. *)
let sse_data_payload line =
  let len = String.length line in
  let body =
    if len > 0 && line.[len - 1] = '\r' then
      String.sub line 0 (len - 1)
    else line
  in
  if String.length body >= 5 && String.sub body 0 5 = "data:"
  then
    Some
      (String.trim
         (String.sub body 5 (String.length body - 5)))
  else None

let track_tool_stream_line open_items terminal line =
  let add key =
    if not (List.mem key !open_items) then
      open_items := key :: !open_items
  in
  let remove key =
    open_items :=
      List.filter (fun item -> item <> key) !open_items
  in
  match sse_data_payload line with
  | None | Some "" | Some "[DONE]" -> ()
  | Some payload -> (
      match Json.parse payload with
      | Error _ -> ()
      | Ok json -> (
          let item_key prefix =
            match get_string "item_id" json with
            | Some id -> prefix ^ id
            | None ->
                prefix
                ^ string_of_int
                    (Option.value
                       (get_int "output_index" json)
                       ~default:0)
          in
          match get_string "type" json with
          | Some
              ( "response.function_call_arguments.delta"
              | "response.custom_tool_call_input.delta" ) ->
              add (item_key "responses:")
          | Some
              ( "response.function_call_arguments.done"
              | "response.custom_tool_call_input.done" ) ->
              remove (item_key "responses:")
          | Some "response.output_item.done" -> (
              match get "item" json with
              | Some item
                when get_string "type" item
                     = Some "function_call"
                     || get_string "type" item
                        = Some "custom_tool_call" ->
                  (match get_string "id" item with
                   | Some id -> remove ("responses:" ^ id)
                   | None -> ());
                  remove
                    ("responses:"
                    ^ string_of_int
                        (Option.value
                           (get_int "output_index" json)
                           ~default:0))
              | _ -> ())
          | Some
              ( "response.completed" | "response.incomplete"
              | "response.failed" ) ->
              terminal := true;
              open_items := []
          | Some "error" -> terminal := true
          | Some "content_block_start" -> (
              match get "content_block" json with
              | Some block
                when get_string "type" block
                     = Some "tool_use" ->
                  add
                    ("anthropic:"
                    ^ string_of_int
                        (Option.value
                           (get_int "index" json)
                           ~default:0))
              | _ -> ())
          | Some "content_block_delta" -> (
              match get "delta" json with
              | Some delta
                when get_string "type" delta
                     = Some "input_json_delta" ->
                  add
                    ("anthropic:"
                    ^ string_of_int
                        (Option.value
                           (get_int "index" json)
                           ~default:0))
              | _ -> ())
          | Some "content_block_stop" ->
              remove
                ("anthropic:"
                ^ string_of_int
                    (Option.value (get_int "index" json)
                       ~default:0))
          | Some "message_stop" -> terminal := true
          | _ -> (
              (* OpenAI chat chunks carry no top-level type:
                 tool_calls deltas open an item, a non-null
                 finish_reason completes the stream. *)
              match get "choices" json with
              | Some (Json.Array choices) ->
                  List.iter
                    (fun choice ->
                      (match get "delta" choice with
                       | Some delta -> (
                           match get "tool_calls" delta with
                           | Some (Json.Array (_ :: _)) ->
                               add
                                 ("chat:"
                                 ^ string_of_int
                                     (Option.value
                                        (get_int "index"
                                           choice)
                                        ~default:0))
                           | _ -> ())
                       | None -> ());
                      match get "finish_reason" choice with
                      | Some (Json.String _) ->
                          terminal := true;
                          open_items := []
                      | _ -> ())
                    choices
              | _ -> ())))

let incomplete_tool_arguments_event inbound =
  let message =
    "incomplete_function_call_arguments: remote model \
     stream ended before tool arguments were complete; \
     the request was not replayed automatically"
  in
  if inbound = "anthropic" then
    "event: error\ndata: "
    ^ Json.to_string
        (Json.Object
           [ ("type", Json.String "error");
             ( "error",
               Json.Object
                 [ ("type", Json.String "api_error");
                   ("message", Json.String message) ] ) ])
    ^ "\n\n"
  else
    "event: error\ndata: "
    ^ Json.to_string
        (Json.Object
           [ ("type", Json.String "error");
             ( "code",
               Json.String
                 "incomplete_function_call_arguments" );
             ("message", Json.String message) ])
    ^ "\n\n"

let body_model body =
  match Json.parse body with
  | Ok json -> get_string_default "model" "" json
  | Error _ -> ""

(* stripModelContextVariant: trailing [200k]/[1m] context
   variant suffix; mapping lookup uses the base model and
   the suffix is preserved on the mapped result *)
let split_context_variant model =
  let len = String.length model in
  if len > 3 && model.[len - 1] = ']' then
    match String.rindex_opt model '[' with
    | Some open_ ->
        let inside =
          String.sub model (open_ + 1) (len - open_ - 2)
          |> String.trim |> String.lowercase_ascii
        in
        let valid =
          let n = String.length inside in
          n >= 2
          && (inside.[n - 1] = 'k' || inside.[n - 1] = 'm')
          &&
          let digits = String.sub inside 0 (n - 1) in
          String.for_all
            (fun c -> (c >= '0' && c <= '9') || c = '.')
            digits
        in
        if valid && open_ > 0 then
          (String.sub model 0 open_, String.sub model open_ (len - open_))
        else (model, "")
    | None -> (model, "")
  else (model, "")

let plain_mapping_to group model =
  match get "modelMapping" group with
  | Some (Json.Array rules) ->
      List.find_map
        (fun rule ->
          if get_string "from" rule = Some model then
            get_string "to" rule
          else None)
        rules
  | _ -> None

(* resolveMappedModel: plain mapping chain, max 8 hops,
   cycle-safe, context-variant suffix preserved *)
let resolve_plain_chain group selected =
  let base, suffix = split_context_variant selected in
  let rec loop hops seen model =
    if hops >= 8 || List.mem model seen then model
    else
      let seen = model :: seen in
      let next =
        match plain_mapping_to group model with
        | Some _ as found -> found
        | None ->
            if suffix <> "" && model = selected then
              Option.map
                (fun mapped -> mapped ^ suffix)
                (plain_mapping_to group base)
            else None
      in
      match next with
      | None -> model
      | Some next when next = model -> model
      | Some next -> loop (hops + 1) seen next
  in
  loop 0 [] selected

(* Advanced + plain mapping chain across providers/groups:
   max 8 hops total, cycle detection on
   (provider, group, model); an advanced rule whose target
   provider/group is missing, trashed, disabled or an image
   group is ignored as a whole (plain mapping then applies
   in the current group). Returns provider, group, upstream
   model, whether any advanced hop was taken. *)
let resolve_mapping store provider group model =
  let rec loop hops seen provider group model advanced_used =
    let key =
      provider_id provider ^ "/" ^ group_id group ^ "/" ^ model
    in
    if hops >= 8 || List.mem key seen then
      (provider, group, model, advanced_used)
    else
      let seen = key :: seen in
      let base, suffix = split_context_variant model in
      let advanced =
        match get "advancedModelMapping" group with
        | Some (Json.Array rules) ->
            List.find_opt
              (fun rule ->
                (get_string "requestModel" rule = Some model
                 || (suffix <> ""
                     && get_string "requestModel" rule = Some base))
                && get_bool "enabled" rule <> Some false)
              rules
        | _ -> None
      in
      match advanced with
      | None ->
          ( provider,
            group,
            resolve_plain_chain group model,
            advanced_used )
      | Some rule -> (
          let target_model =
            let target =
              get_string_default "targetModel" model rule
            in
            if
              suffix <> ""
              && get_string "requestModel" rule = Some base
              && snd (split_context_variant target) = ""
            then target ^ suffix
            else target
          in
          let target_provider =
            match get_string "targetProviderId" rule with
            | Some id -> (
                match find_provider store id with
                | Some found when not (provider_trashed found) ->
                    Some found
                | _ -> None)
            | None -> Some provider
          in
          let target_group =
            match
              (target_provider, get_string "targetGroupId" rule)
            with
            | Some target_provider, Some id -> (
                match find_group target_provider id with
                | Some found
                  when group_enabled found
                       && not (group_is_image found) ->
                    Some found
                | _ -> None)
            | Some _, None -> Some group
            | None, _ -> None
          in
          match (target_provider, target_group) with
          | Some target_provider, Some target_group ->
              loop (hops + 1) seen target_provider target_group
                target_model true
          | _ ->
              ( provider,
                group,
                resolve_plain_chain group model,
                advanced_used ))
  in
  loop 0 [] provider group model false

(* Ordered key attempts for one request (orderedRelayKeys):
   polling advances the in-memory cursor once per request,
   random starts anywhere, single starts at 0; every mode
   returns the whole pool so a rejected key fails over to
   the next. [advance=false] is a preview (rotate command)
   and must not move the cursor. *)
let key_attempts ?(advance = true) provider group =
  let keys = effective_keys provider group in
  match keys with
  | [] -> []
  | [ only ] -> [ only ]
  | _ ->
      let start =
        match get_string_default "keyMode" "polling" group with
        | "single" -> 0
        | "random" ->
            if advance then random_index (List.length keys) else 0
        | _ ->
            cursor_start (entry_id provider group)
              (List.length keys) ~advance
      in
      List.init (List.length keys) (fun i ->
          List.nth keys ((start + i) mod List.length keys))

(* Request limit window: peek at the gate, consume only
   once the request is actually dispatched upstream, so a
   request rejected by later validation (protocol, mapping,
   missing credential) does not burn the window. *)
let rate_window provider group =
  match
    ( get_int "requestLimit" group,
      get_int "requestIntervalSeconds" group )
  with
  | Some limit, Some interval when limit > 0 && interval > 0 ->
      Some (limit, interval)
  | _ -> None

let rate_would_limit provider group =
  match rate_window provider group with
  | None -> false
  | Some (limit, interval) ->
      let key = entry_id provider group in
      let now = Unix.gettimeofday () in
      Mutex.lock gateway_mutex;
      let recent =
        Hashtbl.find_opt rate_windows key
        |> Option.value ~default:[]
        |> List.filter (fun at -> now -. at < float_of_int interval)
      in
      Hashtbl.replace rate_windows key recent;
      Mutex.unlock gateway_mutex;
      List.length recent >= limit

let rate_consume provider group =
  match rate_window provider group with
  | None -> ()
  | Some (_, interval) ->
      let key = entry_id provider group in
      let now = Unix.gettimeofday () in
      Mutex.lock gateway_mutex;
      let recent =
        Hashtbl.find_opt rate_windows key
        |> Option.value ~default:[]
        |> List.filter (fun at -> now -. at < float_of_int interval)
      in
      Hashtbl.replace rate_windows key (now :: recent);
      Mutex.unlock gateway_mutex

(* quotaExceeded: a negative (or absent) quota is unlimited *)
let quota_exceeded json =
  match get_float "quotaUsd" json with
  | Some quota when quota >= 0.0 ->
      Option.value (get_float "usedQuotaUsd" json) ~default:0.0
      >= quota
  | _ -> false

(* One upstream attempt via curl -i -L. Headers must arrive
   within 30s (RELAY_UPSTREAM_HEADERS_TIMEOUT_MS); the body
   stream itself has no total deadline. The caller owns
   [close_upstream], which closes every channel, reaps the
   curl child (no zombies/fd leaks) and removes the 0600
   config file on every path. *)
type upstream = {
  status : int;
  headers : (string * string) list;
  ic : in_channel;
  oc : out_channel;
  pid : int;
  config_path : string;
  body_path : string option;
  mutable leftover : string;
  mutable closed : bool;
}

exception Upstream_error of string

let close_upstream up =
  if not up.closed then begin
    up.closed <- true;
    (try close_in_noerr up.ic with Sys_error _ -> ());
    (try close_out_noerr up.oc with Sys_error _ -> ());
    (try Unix.kill up.pid Sys.sigterm with Unix.Unix_error _ -> ());
    (* bounded reap: a curl that ignores SIGTERM must not hang
       the gateway thread (and every later close) forever *)
    (try
       let grace = Unix.gettimeofday () +. 2.0 in
       let rec reap () =
         match Unix.waitpid [ Unix.WNOHANG ] up.pid with
         | 0, _ ->
             if Unix.gettimeofday () >= grace then begin
               (try Unix.kill up.pid Sys.sigkill
                with Unix.Unix_error _ -> ());
               ignore (Unix.waitpid [] up.pid)
             end
             else begin
               Unix.sleepf 0.02;
               reap ()
             end
         | _ -> ()
       in
       reap ()
     with Unix.Unix_error _ -> ());
    (try Sys.remove up.config_path with Sys_error _ -> ());
    match up.body_path with
    | Some path -> (try Sys.remove path with Sys_error _ -> ())
    | None -> ()
  end

(* Body reads get an idle bound, not just the 30s headers
   deadline: a relay that sends headers then stalls mid-stream
   otherwise hangs the gateway thread and the client session
   forever (the cxu freeze). Raw-fd select+read, never the
   buffered channel, so no bytes hide in a channel buffer
   while select waits. CXU_UPSTREAM_IDLE_TIMEOUT_SEC overrides;
   0 disables (explicit opt-out only). *)
let upstream_idle_timeout () =
  match Sys.getenv_opt "CXU_UPSTREAM_IDLE_TIMEOUT_SEC" with
  | Some text -> (
      match float_of_string_opt (String.trim text) with
      | Some seconds when seconds >= 0.0 -> seconds
      | _ -> 180.0)
  | None -> 180.0

let read_upstream up buf offset length =
  let pending = String.length up.leftover in
  if pending > 0 then begin
    let count = min pending length in
    Bytes.blit_string up.leftover 0 buf offset count;
    up.leftover <-
      String.sub up.leftover count (pending - count);
    count
  end
  else begin
    let idle = upstream_idle_timeout () in
    let fd = Unix.descr_of_in_channel up.ic in
    if idle > 0.0 then begin
      let deadline = Unix.gettimeofday () +. idle in
      let rec wait_ready () =
        let remaining = deadline -. Unix.gettimeofday () in
        if remaining <= 0.0 then
          raise
            (Upstream_error
               (Printf.sprintf
                  "upstream stalled: no body bytes for %.0fs (CXU_UPSTREAM_IDLE_TIMEOUT_SEC)"
                  idle));
        match
          try Unix.select [ fd ] [] [] remaining
          with Unix.Unix_error (Unix.EINTR, _, _) -> ([], [], [])
        with
        | [], _, _ -> wait_ready ()
        | _ -> ()
      in
      wait_ready ()
    end;
    Unix.read fd buf offset length
  end

let upstream_attempt ~timeout ~meth ~url ~headers ~body =
  (* auth headers + url via a 0600 curl config file, never
     argv (ps-visible); [timeout] (cxu-test) caps the whole
     attempt via curl -m, gateway attempts leave it unset so
     only the 30s headers deadline applies *)
  let config_path, config_oc =
    Filename.open_temp_file ~mode:[ Open_wronly ] "cxu-curl" ".conf"
  in
  Unix.chmod config_path 0o600;
  let config_escape = curl_config_escape in
  output_string config_oc
    (String.concat ""
       (List.map
          (fun (name, value) ->
            "header = \"" ^ config_escape (name ^ ": " ^ value)
            ^ "\"\n")
          headers)
     ^ "url = \"" ^ config_escape url ^ "\"\n");
  close_out config_oc;
  let body_path =
    if body = "" || meth = "HEAD" || meth = "GET" then None
    else begin
      let path, oc =
        Filename.open_temp_file ~mode:[ Open_wronly ] "cxu-body"
          ".bin"
      in
      Unix.chmod path 0o600;
      output_string oc body;
      close_out oc;
      Some path
    end
  in
  let args =
    [ "curl"; "-s"; "-N"; "-i"; "-L"; "--max-redirs"; "20";
      "--connect-timeout"; "30" ]
    @ (if timeout > 0 then [ "-m"; string_of_int timeout ]
       else [])
    @ (if meth = "HEAD" then [ "--head" ] else [ "-X"; meth ])
    @ [ "-K"; config_path ]
    @ (match body_path with
       | Some path -> [ "--data-binary"; "@" ^ path ]
       | None -> [])
  in
  let stdin_rd, stdin_wr = Unix.pipe () in
  let stdout_rd, stdout_wr = Unix.pipe () in
  let devnull =
    Unix.openfile devnull_path [ Unix.O_WRONLY ] 0
  in
  let pid =
    try
      Unix.create_process "curl" (Array.of_list args) stdin_rd
        stdout_wr devnull
    with error ->
      Unix.close stdin_rd;
      Unix.close stdin_wr;
      Unix.close stdout_rd;
      Unix.close stdout_wr;
      Unix.close devnull;
      (try Sys.remove config_path with Sys_error _ -> ());
      (match body_path with
       | Some path -> (try Sys.remove path with Sys_error _ -> ())
       | None -> ());
      raise error
  in
  Unix.close stdin_rd;
  Unix.close stdout_wr;
  Unix.close devnull;
  let ic = Unix.in_channel_of_descr stdout_rd in
  let oc = Unix.out_channel_of_descr stdin_wr in
  let up =
    {
      status = 0;
      headers = [];
      ic;
      oc;
      pid;
      config_path;
      body_path;
      leftover = "";
      closed = false;
    }
  in
  try
    close_out oc;
    (* buffered header reader with a 30s deadline *)
    let deadline =
      Unix.gettimeofday ()
      +. (if timeout > 0 then
            min 30.0 (float_of_int timeout)
          else 30.0)
    in
    let pending = ref "" in
    let rec fill () =
      let remaining = deadline -. Unix.gettimeofday () in
      if remaining <= 0.0 then
        raise (Upstream_error "upstream headers timed out after 30s");
      let ready, _, _ =
        try Unix.select [ stdout_rd ] [] [] remaining
        with Unix.Unix_error (Unix.EINTR, _, _) -> ([], [], [])
      in
      if ready = [] then
        (* EINTR before the deadline: retry, not a timeout. *)
        if Unix.gettimeofday () < deadline then fill ()
        else
          raise (Upstream_error "upstream headers timed out after 30s")
      else begin
      let chunk = Bytes.create 16384 in
      let got = Unix.read stdout_rd chunk 0 16384 in
      if got = 0 then raise End_of_file;
      pending := !pending ^ Bytes.sub_string chunk 0 got
      end
    in
    let read_line () =
      let rec go () =
        match String.index_opt !pending '\n' with
        | Some index ->
            let line = String.sub !pending 0 index in
            pending :=
              String.sub !pending (index + 1)
                (String.length !pending - index - 1);
            String.trim line
        | None ->
            fill ();
            go ()
      in
      go ()
    in
    let read_exact count =
      while String.length !pending < count do
        fill ()
      done;
      let text = String.sub !pending 0 count in
      pending :=
        String.sub !pending count (String.length !pending - count);
      text
    in
    let skip_body headers =
      let transfer =
        Option.value (header_value headers "transfer-encoding")
          ~default:""
        |> String.lowercase_ascii
      in
      if contains_sub transfer "chunked" then begin
        let rec chunks () =
          let size_text = read_line () in
          let size =
            int_of_string_opt
              ("0x"
              ^ (match String.split_on_char ';' size_text with
                 | first :: _ -> String.trim first
                 | [] -> "0"))
            |> Option.value ~default:0
          in
          if size > 0 then begin
            ignore (read_exact (size + 2));
            chunks ()
          end
          else begin
            (* trailer lines until blank *)
            let rec trailer () =
              if read_line () <> "" then trailer ()
            in
            trailer ()
          end
        in
        chunks ()
      end
      else
        match header_value headers "content-length" with
        | Some value ->
            let count =
              Option.value (int_of_string_opt (String.trim value))
                ~default:0
            in
            if count > 0 then ignore (read_exact count)
        | None -> ()
    in
    let rec read_block last_redirect =
      let status_line =
        try read_line ()
        with End_of_file -> (
          match last_redirect with
          | Some (status, headers) ->
              (* curl did not follow (no Location/max-redirs):
                 the redirect itself is the response *)
              raise
                (Upstream_error
                   (Printf.sprintf "redirect:%d:%s" status
                      (String.concat "\n"
                         (List.map
                            (fun (name, value) ->
                              name ^ ": " ^ value)
                            headers))))
          | None -> raise End_of_file)
      in
      let rec read_headers acc =
        let line = read_line () in
        if line = "" then List.rev acc
        else read_headers (line :: acc)
      in
      let header_lines = read_headers [] in
      let status =
        match String.split_on_char ' ' (String.trim status_line) with
        | _ :: code :: _ ->
            Option.value (int_of_string_opt code) ~default:502
        | _ -> 502
      in
      let headers = parse_headers header_lines in
      if status >= 100 && status < 200 && status <> 101 then
        read_block last_redirect
      else if
        List.mem status [ 301; 302; 303; 307; 308 ]
        && header_value headers "location" <> None
      then begin
        if meth <> "HEAD" then skip_body headers;
        read_block (Some (status, headers))
      end
      else (status, headers)
    in
    let status, response_headers =
      try read_block None
      with Upstream_error message
        when String.length message > 9
             && String.sub message 0 9 = "redirect:" ->
          let rest =
            String.sub message 9 (String.length message - 9)
          in
          (match String.index_opt rest ':' with
           | Some index ->
               let status =
                 Option.value
                   (int_of_string_opt (String.sub rest 0 index))
                   ~default:502
               in
               let lines =
                 String.split_on_char '\n'
                   (String.sub rest (index + 1)
                      (String.length rest - index - 1))
               in
               (status, parse_headers lines)
           | None -> raise (Upstream_error message))
    in
    { up with status; headers = response_headers; leftover = !pending }
  with error ->
    (try Unix.kill pid Sys.sigterm with Unix.Unix_error _ -> ());
    close_upstream up;
    raise error

(* ---- usage accounting / pricing / auto-ban ---- *)

(* Structured usage parsing (tokenUsage.ts
   normalizeTokenUsage): only real usage objects count, so
   token counts quoted inside message text cannot inflate
   billing the way substring scanning did. *)
let usage_int json fields =
  List.find_map
    (fun field ->
      match get_float field json with
      | Some value when value >= 0.0 -> Some (int_of_float value)
      | _ -> None)
    fields
  |> Option.value ~default:0

let normalize_usage usage =
  let details name =
    match get name usage with
    | Some (Json.Object _ as json) -> json
    | _ -> Json.Object []
  in
  let prompt_details =
    let first = details "prompt_tokens_details" in
    if fields_of first <> [] then first
    else details "input_tokens_details"
  in
  let completion_details =
    let first = details "completion_tokens_details" in
    if fields_of first <> [] then first
    else details "output_tokens_details"
  in
  let has field = get field usage <> None in
  let responses_shape =
    (has "input_tokens_details" || has "output_tokens_details")
    && not (has "cache_read_input_tokens")
    && not (has "cache_creation_input_tokens")
  in
  let source =
    if responses_shape then "openai"
    else if
      has "cache_read_input_tokens"
      || has "cache_creation_input_tokens" || has "input_tokens"
    then "anthropic"
    else if has "promptTokenCount" || has "cachedContentTokenCount"
    then "gemini"
    else "openai"
  in
  let input =
    usage_int usage
      [ "inputTokens"; "input_tokens"; "prompt_tokens";
        "promptTokenCount" ]
  in
  let cached =
    let direct =
      usage_int usage
        [ "cachedInputTokens"; "cached_input_tokens";
          "cache_read_input_tokens"; "cached_tokens";
          "cachedContentTokenCount" ]
    in
    if direct > 0 then direct
    else usage_int prompt_details [ "cached_tokens" ]
  in
  let cache_write =
    let direct =
      usage_int usage
        [ "cacheWriteInputTokens"; "cache_write_input_tokens";
          "cache_creation_input_tokens"; "cache_write_tokens" ]
    in
    if direct > 0 then direct
    else usage_int prompt_details [ "cache_write_tokens" ]
  in
  let output =
    usage_int usage
      [ "outputTokens"; "output_tokens"; "completion_tokens";
        "candidatesTokenCount" ]
  in
  let reasoning =
    let direct =
      usage_int usage
        [ "reasoningOutputTokens"; "reasoning_output_tokens";
          "reasoning_tokens"; "reasoningTokenCount" ]
    in
    if direct > 0 then direct
    else
      usage_int completion_details
        [ "reasoning_tokens"; "reasoningTokenCount" ]
  in
  if
    input = 0 && cached = 0 && cache_write = 0 && output = 0
    && reasoning = 0
  then None
  else
    let raw_total =
      match
        usage_int usage [ "totalTokens"; "total_tokens" ]
      with
      | 0 -> None
      | total -> Some total
    in
    let reasoning_included =
      (source = "anthropic" && reasoning = 0)
      || get_bool "reasoningIncludedInOutput" usage = Some true
    in
    let inclusive_input =
      if source = "openai" || source = "gemini" then
        max input (cached + cache_write)
      else
        match raw_total with
        | Some total when cached + cache_write > 0 ->
            let exclusive = input + cached + cache_write in
            let inclusive = max input (cached + cache_write) in
            let output_hyp =
              if reasoning_included then max output reasoning
              else output + reasoning
            in
            if
              abs (total - (inclusive + output_hyp)) + 1
              < abs (total - (exclusive + output_hyp))
            then inclusive
            else exclusive
        | _ -> input + cached + cache_write
    in
    let inclusive_output =
      if
        reasoning_included || source = "openai"
        || source = "gemini"
      then max output reasoning
      else output + reasoning
    in
    Some
      {
        input_tokens = inclusive_input;
        cached_input_tokens = cached;
        cache_write_input_tokens = cache_write;
        output_tokens = inclusive_output;
        reasoning_output_tokens = reasoning;
      }

let usage_candidates json =
  let from obj =
    List.filter_map
      (fun field ->
        match get field obj with
        | Some (Json.Object _ as usage) -> Some usage
        | _ -> None)
      [ "usage"; "usageMetadata" ]
  in
  from json
  @ (match get "message" json with
     | Some message -> from message
     | None -> [])
  @
  match get "response" json with
  | Some response -> from response
  | None -> []

(* Final usage from a JSON body or an SSE stream. Anthropic
   splits input (message_start) and output (message_delta),
   so candidates merge by per-field max. *)
let usage_of_body text =
  let jsons =
    let whole =
      match Json.parse text with Ok json -> [ json ] | Error _ -> []
    in
    let sse =
      String.split_on_char '\n' text
      |> List.filter_map (fun line ->
             let line = String.trim line in
             if
               String.length line > 5
               && String.sub line 0 5 = "data:"
             then
               let payload =
                 String.trim
                   (String.sub line 5 (String.length line - 5))
               in
               if payload = "[DONE]" then None
               else
                 match Json.parse payload with
                 | Ok json -> Some json
                 | Error _ -> None
             else None)
    in
    whole @ sse
  in
  let usages =
    List.concat_map usage_candidates jsons
    |> List.filter_map normalize_usage
  in
  match usages with
  | [] -> None
  | first :: rest ->
      Some
        (List.fold_left
           (fun acc usage ->
             {
               input_tokens =
                 max acc.input_tokens usage.input_tokens;
               cached_input_tokens =
                 max acc.cached_input_tokens
                   usage.cached_input_tokens;
               cache_write_input_tokens =
                 max acc.cache_write_input_tokens
                   usage.cache_write_input_tokens;
               output_tokens =
                 max acc.output_tokens usage.output_tokens;
               reasoning_output_tokens =
                 max acc.reasoning_output_tokens
                   usage.reasoning_output_tokens;
             })
           first rest)

(* Tiered context: ratio of the tier whose [minTokens,
   maxTokens] window contains the input size (max null =
   infinity); 1.0 when disabled or no tier matches. *)
let tier_ratio group input_tokens =
  if get_bool "enableTieredContext" group <> Some true then 1.0
  else
    match get "tieredContextRatios" group with
    | Some (Json.Array tiers) ->
        List.find_map
          (fun tier ->
            let min_tokens =
              Option.value (get_int "minTokens" tier) ~default:0
            in
            let in_window =
              input_tokens >= min_tokens
              &&
              match get_int "maxTokens" tier with
              | Some max_tokens -> input_tokens <= max_tokens
              | None -> true
            in
            if in_window then get_float "ratio" tier else None)
          tiers
        |> Option.value ~default:1.0
    | _ -> 1.0

(* Pricing (tokenPricing.ts): provider modelRates over the
   default table, cache read/write priced separately, group
   ratio and tier ratio as multipliers. No rate for the
   model = no cost and no quota accumulation; never an
   invented per-token formula. *)
let default_model_rates =
  [
    ("gpt-5.5", 5.0, 0.5, 5.0, 30.0);
    ("gpt-5.4", 2.5, 0.25, 2.5, 15.0);
    ("gpt-5.6-sol", 5.0, 0.5, 5.0, 30.0);
  ]

let price_usage provider group model usage =
  let rates =
    let from json =
      match get "modelRates" json with
      | Some (Json.Array rates) -> rates
      | _ -> []
    in
    let provider_rates = from provider in
    if provider_rates <> [] then provider_rates else from group
  in
  let base_model, _ = split_context_variant (String.trim model) in
  let find_rate rates name =
    List.find_opt
      (fun rate -> get_string "model" rate = Some name)
      rates
  in
  let primary =
    match find_rate rates (String.trim model) with
    | Some _ as found -> found
    | None -> find_rate rates base_model
  in
  let fallback =
    List.find_opt
      (fun (name, _, _, _, _) ->
        name = String.trim model || name = base_model)
      default_model_rates
  in
  let field name =
    match primary with
    | Some rate -> get_float name rate
    | None -> None
  in
  let fallback_field index =
    match fallback with
    | Some (_, input, cached, write, output) ->
        Some
          (match index with
           | 0 -> input
           | 1 -> cached
           | 2 -> write
           | _ -> output)
    | None -> None
  in
  let input_rate =
    match field "inputUsdPerMillion" with
    | Some _ as value -> value
    | None -> fallback_field 0
  in
  let output_rate =
    match field "outputUsdPerMillion" with
    | Some _ as value -> value
    | None -> fallback_field 3
  in
  match (input_rate, output_rate) with
  | Some input_rate, Some output_rate ->
      let cached_rate =
        match field "cachedInputUsdPerMillion" with
        | Some value -> value
        | None ->
            Option.value (fallback_field 1) ~default:input_rate
      in
      let write_rate =
        match field "cacheWriteUsdPerMillion" with
        | Some value -> value
        | None ->
            Option.value (fallback_field 2) ~default:input_rate
      in
      let model_multiplier =
        Option.value (field "multiplier") ~default:1.0
      in
      let multiplier name =
        Option.value (field name) ~default:model_multiplier
      in
      let group_ratio =
        match get_float "groupRatio" group with
        | Some ratio when ratio >= 0.0 -> ratio
        | _ -> 1.0
      in
      let cached = max 0 usage.cached_input_tokens in
      let cache_write = max 0 usage.cache_write_input_tokens in
      let cache_sum = cached + cache_write in
      let uncached =
        if usage.input_tokens >= cache_sum then
          usage.input_tokens - cache_sum
        else max 0 usage.input_tokens
      in
      let tier = tier_ratio group usage.input_tokens in
      let part tokens rate mult =
        float_of_int tokens *. rate /. 1000000.0 *. mult
        *. group_ratio *. tier
      in
      Some
        (part uncached input_rate (multiplier "inputMultiplier")
        +. part cached cached_rate
             (multiplier "cacheReadMultiplier")
        +. part cache_write write_rate
             (multiplier "cacheWriteMultiplier")
        +. part usage.output_tokens output_rate
             (multiplier "outputMultiplier"))
  | _ -> None

(* Charge a successful request's usage into usedQuotaUsd on
   group and provider, incrementally under the store lock.
   Returns the priced cost, or None when the model has no
   rate (quota untouched). *)
let record_usage provider group model usage =
  match price_usage provider group model usage with
  | None -> None
  | Some cost ->
      if cost > 0.0 then
        update_store (fun store ->
            match find_provider store (provider_id provider) with
            | Some current_provider -> (
                match
                  find_group current_provider (group_id group)
                with
                | Some current_group ->
                    let add json =
                      set_field "usedQuotaUsd"
                        (num_float
                           (Option.value
                              (get_float "usedQuotaUsd" json)
                              ~default:0.0
                           +. cost))
                        json
                    in
                    Some
                      (replace_provider store
                         (add
                            (replace_group current_provider
                               (add current_group))))
                | None -> None)
            | None -> None);
      Some cost

(* autoBan (new-api channel semantics): a final 401/403
   after the whole key pool failed disables the group until
   the user re-enables it. Free/keyless groups are exempt:
   a 403 from a free tier is not a dead credential and must
   not permanently disable the group. *)
let auto_ban provider group status =
  if
    get_bool "autoBan" group = Some true
    && List.mem status [ 401; 403 ]
    && get_string_default "status" "enabled" group = "enabled"
    && get_string_default "authType" "inherit" group <> "none"
    && not (is_free_group provider group)
    && effective_keys provider group <> []
  then
    update_store (fun store ->
        match find_provider store (provider_id provider) with
        | Some current_provider -> (
            match find_group current_provider (group_id group) with
            | Some current_group
              when get_string_default "status" "enabled"
                     current_group
                   = "enabled" ->
                let banned =
                  current_group
                  |> set_field "status" (Json.String "disabled")
                  |> set_field "bannedAt" (num_int (now_ms ()))
                  |> set_field "banReason"
                       (Json.String
                          (Printf.sprintf
                             "auto-ban: upstream HTTP %d for all \
                              keys"
                             status))
                in
                Some
                  (replace_provider store
                     (replace_group current_provider banned))
            | _ -> None)
        | None -> None)

(* Fallback target: enableFallback + fallbackGroupName (same
   provider, by id or name) and/or fallbackChannelId (another
   provider; its fallbackGroupName group, else first enabled
   group). Disabled targets are skipped. *)
let fallback_target store provider group =
  if get_bool "enableFallback" group <> Some true then None
  else
    let target_provider =
      match get_string "fallbackChannelId" group with
      | Some channel when channel <> "" -> (
          match find_provider store channel with
          | Some found when not (provider_trashed found) -> found
          | _ -> provider)
      | _ -> provider
    in
    let enabled group =
      group_enabled group && not (group_is_image group)
    in
    let by_name =
      match get_string "fallbackGroupName" group with
      | Some name when name <> "" ->
          find_group target_provider name
      | _ -> None
    in
    let candidate =
      match by_name with
      | Some _ as found -> found
      | None ->
          if provider_id target_provider = provider_id provider
          then None
          else
            List.find_opt enabled (groups_of target_provider)
    in
    match candidate with
    | Some target
      when enabled target
           && entry_id target_provider target
              <> entry_id provider group ->
        Some (target_provider, target)
    | _ -> None

(* ---- command blacklist (codex-react-ui commandBlacklist.ts) ----
   The gateway cannot intercept tool execution (no hooks, by
   design), so the policy is exposed as /cxu-replay check
   with the same builtin rules, custom fragments and network
   allowlist semantics; group fields drive it. *)

(* Builtin rules ported from commandBlacklist.ts
   BUILTIN_RULES. Str regexps have no lookahead: the
   rm --help/--version exemption and the .pub/ path guard
   are applied as post-checks in [blacklist_inspect]. *)
let ssh_key_names =
  "\\bid_\\(rsa\\|dsa\\|ecdsa\\|ed25519\\|ed448\\|xmss\\)\\(_sk\\)?\\b\
   \\|\\bauthorized_keys2?\\b\\|\\bknown_hosts2?\\b\
   \\|\\bssh_host_[a-z0-9_]*key\\b\
   \\|\\.\\(pub\\|pem\\|ppk\\)\\([^/]\\|$\\)\
   \\|-----begin[a-z ]*private key"

let ssh_secret_path =
  "\\([\\\\/]\\.ssh\\b\\|\\.ssh[\\\\/]\\|" ^ ssh_key_names ^ "\\)"

let ssh_secret_loose = "\\(\\.ssh\\b\\|" ^ ssh_key_names ^ "\\)"

let probe_verbs =
  "ls\\|dir\\|vdir\\|ll\\|stat\\|file\\|wc\\|du\\|tree\\|find\\|fd\
   \\|locate\\|readlink\\|realpath\\|test\\|attrib\\|icacls\
   \\|takeown\\|get-childitem\\|gci\\|get-item\\|gi\
   \\|get-itemproperty\\|test-path\\|resolve-path\\|get-acl\
   \\|select-string\\|sls\\|findstr\\|where\\|whereis\\|which\
   \\|compgen"

let blacklist_rules =
  [
    ( "file-delete",
      "file or directory deletion",
      "file-delete",
      "\\(^\\|[ \t;&|]\\)\\(sudo[ \t]+\\|doas[ \t]+\\|command[ \t]+\
       \\|env\\([ \t]+[^ \t=]+=[^ \t]+\\)*[ \t]+\\)*\
       \\(rm\\|rmdir\\|unlink\\|shred\\|del\\|erase\\|rd\
       \\|remove-item\\|ri\\)\\b" );
    ( "find-delete",
      "find -delete",
      "file-delete",
      "\\bfind\\b[^;&|]*[ \t]\\(-delete\\|--delete\\)\\b" );
    ( "git-branch-delete",
      "git branch deletion",
      "git-destructive",
      "\\bgit[ \t]+branch\\b[^;&|]*\\(^\\|[ \t]\\)\
       \\(-d\\|-D\\|--delete\\)\\b" );
    ( "git-remote-delete",
      "git remote or remote-ref deletion",
      "git-destructive",
      "\\bgit[ \t]+\\(push\\b[^;&|]*\\(--delete\\|-d\\b\
       \\|[ \t]:[^ \t;&|]+\\)\\|remote[ \t]+\\(remove\\|rm\\|prune\\)\\b\
       \\|update-ref\\b[^;&|]*[ \t]-d\\b\
       \\|symbolic-ref\\b[^;&|]*--delete\\b\\)" );
    ( "git-history-destructive",
      "destructive Git history operation",
      "git-destructive",
      "\\bgit[ \t]+\\(reset\\b[^;&|]*--hard\\b\\|clean\\b\
       \\|checkout\\b[^;&|]*\\([ \t]--[ \t]\\|[ \t]\\.[ \t]*$\\)\
       \\|restore\\b\\|rebase\\b\\|filter-\\(branch\\|repo\\)\\b\
       \\|reflog[ \t]+\\(delete\\|expire\\)\\b\
       \\|tag\\b[^;&|]*\\(^\\|[ \t]\\)-d\\b\
       \\|worktree[ \t]+remove\\b\\|gc\\b[^;&|]*--prune\\b\
       \\|stash[ \t]+\\(drop\\|clear\\)\\b\\|prune\\b\
       \\|notes[ \t]+remove\\b\\|replace[ \t]+-d\\b\\)" );
    ( "git-force-write",
      "forced Git remote update",
      "git-destructive",
      "\\bgit[ \t]+push\\b[^;&|]*\\(--force\\|-f\\b\\|--mirror\\b\\)" );
    ( "disk-format",
      "disk or volume formatting",
      "disk-destructive",
      "\\(^\\|[ \t;&|]\\)\\(format\\(\\.com\\)?\
       \\|mkfs\\(\\.[a-z0-9-]+\\)?\\|diskpart\\|clear-disk\
       \\|format-volume\\)\\b\\|\\bdd\\b[^;&|]*\\bif[ \t]*=" );
    ( "database-destructive",
      "database or persistent-volume deletion",
      "database-destructive",
      "\\b\\(drop[ \t]+\\(database\\|schema\\|table\\|index\\|view\\)\
       \\|truncate[ \t]+\\(table\\b\\|[a-z0-9_]\\)\
       \\|delete[ \t]+from[ \t]+[a-z0-9_]\
       \\|alter[ \t]+table\\b[^;&|]*\\bdrop\\b\
       \\|redis-cli\\b[^;&|]*\\bflush\\(all\\|db\\)\\b\
       \\|\\(mongosh\\|mongo\\)\\b[^;&|]*\\bdropdatabase\\b\
       \\|docker[ \t]+\\(volume\\|system\\)[ \t]+\\(rm\\|prune\\)\\b\
       \\|kubectl[ \t]+delete\\b\
       \\|aws[ \t]+s3[ \t]+rm\\b[^;&|]*--recursive\\b\
       \\|az[ \t]+storage[ \t]+.*\\bdelete\\b\\)" );
    ( "external-http",
      "non-search third-party HTTP request",
      "network-external",
      "\\b\\(curl\\|wget\\|http\\|httpie\\)\\b[^;&|]*\
       \\(https?://\\|\\$[{]?[a-z_][a-z0-9_-]*[}]?\\b\\)\
       \\|\\b\\(invoke-webrequest\\|invoke-restmethod\
       \\|start-bitstransfer\\)\\b\
       \\|\\b\\(python\\|python3\\)\\b[^;&|]*\
       \\(requests?\\.\\(get\\|post\\|put\\|patch\\|delete\\)\
       \\|urllib\\(\\.request\\)?\\)\\b\
       \\|\\bnode\\b[^;&|]*\\(fetch[ \t]*(\\|axios\\.\
       \\(get\\|post\\|put\\|patch\\|delete\\)\\)\
       \\|\\bgit[ \t]+clone[ \t]+https?://\
       \\|\\b\\(scp\\|sftp\\|rsync\\)\\b[^;&|]*\\b\
       \\([a-z0-9._-]+@\\)?[a-z0-9.-]+:\\(/\\|[^ \t;&|]+\\)\
       \\|\\brclone[ \t]+\\(copy\\|sync\\|move\\)\\b" );
    ( "windows-special-read",
      "reading a protected Windows system directory",
      "restricted-read",
      "[a-z]:[\\\\/]+\\(windows\\|program[ _-]?files\
       \\([ \t]*(x86)\\)?\\|programdata\\|\\$recycle\\.bin\
       \\|system[ \t]+volume[ \t]+information\\)\\([\\\\/]\\|$\\)\
       \\|[\\\\/]?\\(windows\\|program[ _-]?files\\|programdata\
       \\|\\$recycle\\.bin\\|system[ \t]+volume[ \t]+information\\)\
       \\([\\\\/]\\|$\\)\
       \\|[a-z]:[\\\\/]+users[\\\\/]+[^\\\\/ \t]+[\\\\/]appdata\
       \\([\\\\/]\\|$\\)" );
    ( "credential-probe",
      "probing for SSH credentials or scanning hosts",
      "restricted-probe",
      "\\(\\b\\(" ^ probe_verbs
      ^ "\\)\\b\\|\\[[ \t]*-[a-z][a-z]?[ \t]\\)[^;&|]*"
      ^ ssh_secret_loose
      ^ "\\|\\bfind\\b[^;&|]*[ \t]-\\(i?name\\|i?path\\|i?regex\
         \\|i?wholename\\)[ \t]+[\"']?[^;&|]*\
         \\(id_[a-z*?]\\|\\.\\(pub\\|pem\\|ppk\\)\\|\\.ssh\\)\
         \\|\\b\\(grep\\|rg\\|ag\\|select-string\\|findstr\\)\\b\
         [^;&|]*\\(private key\\|begin openssh\\|begin rsa\
         \\|ssh-rsa\\|ssh-ed25519\\)\
         \\|\\bssh-keyscan\\b\\|\\bssh\\b[^;&|]*[ \t]-g\\b\
         \\|\\b\\(nmap\\|masscan\\|zmap\\|zgrab\\|rustscan\\|naabu\
         \\|nping\\|hping3?\\|arp-scan\\|arping\\|netdiscover\
         \\|fping\\|nbtscan\\|portqry\\|test-netconnection\\)\\b\
         \\|\\b\\(nc\\|ncat\\|netcat\\)\\b[^;&|]*[ \t]-[a-z]*z[a-z]*\\b" );
    ( "ssh-key-read",
      "reading, copying or exporting SSH key material",
      "restricted-read",
      ssh_secret_path ^ "\\|\\bssh-add\\b[^;&|]*[ \t]-[lle]\\b" );
  ]

(* normalizeCommand: control chars to space, shell-escaped
   separators \; \& \| become real separators, whitespace
   collapsed, lowercased *)
let normalize_command command =
  let buf = Buffer.create (String.length command) in
  let last_space = ref true in
  let emit c =
    if c = ' ' then begin
      if not !last_space then Buffer.add_char buf ' ';
      last_space := true
    end
    else begin
      Buffer.add_char buf c;
      last_space := false
    end
  in
  let len = String.length command in
  let rec go i =
    if i < len then begin
      let c = command.[i] in
      if c = '\\' && i + 1 < len
         && List.mem command.[i + 1] [ ';'; '&'; '|' ]
      then begin
        emit command.[i + 1];
        go (i + 2)
      end
      else begin
        let c =
          if c = '\000' || c = '\r' || c = '\n' || c = '\t'
          then ' '
          else Char.lowercase_ascii c
        in
        emit c;
        go (i + 1)
      end
    end
  in
  go 0;
  String.trim (Buffer.contents buf)

let split_segments command =
  command
  |> Str.global_replace (Str.regexp "&&\\|||") ";"
  |> String.split_on_char ';'
  |> List.concat_map (String.split_on_char '|')
  |> List.concat_map (String.split_on_char '&')
  |> List.map String.trim
  |> List.filter (fun segment -> segment <> "")

(* ssh -i <key> / IdentityFile= masks for connection tools.
   ssh-copy-id / ssh-keygen / ssh-add / ssh-keyscan are NOT
   connection tools: the tool name must not be followed by
   [-a-z0-9_], so their identity arguments stay visible. *)
let mask_connection_identity command =
  let connection =
    Str.regexp
      "^[ \t]*\\(sudo[ \t]+\\|doas[ \t]+\\|command[ \t]+\
       \\|env\\([ \t]+[^ \t=]+=[^ \t]+\\)*[ \t]+\\)*\
       \\(ssh\\|scp\\|sftp\\|rsync\\|git\\)\\([^a-z0-9_-]\\|$\\)"
  in
  let identity_arg =
    Str.regexp
      "\\(^\\|[ \t]\\)-i[ \t]+\\(\"[^\"]*\"\\|'[^']*'\\|[^ \t]+\\)"
  in
  let identity_file =
    Str.regexp
      "\\(^\\|[\"' \t]\\)\\(-o[ \t]+\\)?identityfile[ \t=]+\
       \\(\"[^\"]*\"\\|'[^']*'\\|[^ \t\"']+\\)"
  in
  split_segments command
  |> List.map (fun segment ->
         if Str.string_match connection segment 0 then
           segment
           |> Str.global_replace identity_arg "\\1"
           |> Str.global_replace identity_file "\\1"
         else segment)
  |> String.concat " ; "

let is_private_host host =
  let host = String.lowercase_ascii (String.trim host) in
  let host =
    if
      String.length host >= 2 && host.[0] = '['
      && host.[String.length host - 1] = ']'
    then String.sub host 1 (String.length host - 2)
    else host
  in
  if
    List.mem host [ "localhost"; "localhost.localdomain"; "::1" ]
  then true
  else
    match
      String.split_on_char '.' host
      |> List.map int_of_string_opt
    with
    | [ Some a; Some b; Some c; Some d ]
      when a >= 0 && a <= 255 && b >= 0 && b <= 255 && c >= 0
           && c <= 255 && d >= 0 && d <= 255 ->
        a = 10 || a = 127
        || (a = 172 && b >= 16 && b <= 31)
        || (a = 192 && b = 168)
        || (a = 169 && b = 254)
    | _ ->
        let starts prefix =
          String.length host >= String.length prefix
          && String.sub host 0 (String.length prefix) = prefix
        in
        starts "fc" || starts "fd" || starts "fe80:"

(* (protocol, host, port, path) targets: URLs plus
   scp/sftp/rsync host targets (extractNetworkTargets).
   An explicit default port (:443 https / :80 http) is the
   default endpoint, not a custom port. *)
let network_targets command =
  let normalize_port protocol port =
    match (protocol, port) with
    | Some "https", Some "443" -> None
    | Some "http", Some "80" -> None
    | _ -> port
  in
  let url_re = Str.regexp "https?://[^ \t'\"`;&|)]+" in
  let rec collect_urls pos acc =
    match
      try Some (Str.search_forward url_re command pos)
      with Not_found -> None
    with
    | None -> List.rev acc
    | Some _ ->
        let raw = Str.matched_string command in
        let rest = Str.match_end () in
        let parsed =
          match String.index_opt raw ':' with
          | Some colon ->
              let protocol = String.sub raw 0 colon in
              let after =
                String.sub raw (colon + 3)
                  (String.length raw - colon - 3)
              in
              let slash =
                Option.value (String.index_opt after '/')
                  ~default:(String.length after)
              in
              let authority = String.sub after 0 slash in
              let path =
                if slash < String.length after then
                  String.sub after slash
                    (String.length after - slash)
                else "/"
              in
              let authority =
                match String.rindex_opt authority '@' with
                | Some at ->
                    String.sub authority (at + 1)
                      (String.length authority - at - 1)
                | None -> authority
              in
              let host, port =
                if
                  String.length authority > 0
                  && authority.[0] = '['
                then
                  match String.index_opt authority ']' with
                  | Some close ->
                      let host =
                        String.sub authority 1 (close - 1)
                      in
                      let port =
                        if
                          close + 1 < String.length authority
                          && authority.[close + 1] = ':'
                        then
                          Some
                            (String.sub authority (close + 2)
                               (String.length authority - close
                                - 2))
                        else None
                      in
                      (host, port)
                  | None -> (authority, None)
                else
                  match String.rindex_opt authority ':' with
                  | Some p ->
                      ( String.sub authority 0 p,
                        Some
                          (String.sub authority (p + 1)
                             (String.length authority - p - 1)) )
                  | None -> (authority, None)
              in
              if host = "" then None
              else
                Some
                  ( Some protocol,
                    String.lowercase_ascii host,
                    normalize_port (Some protocol) port,
                    Some path )
          | None -> None
        in
        collect_urls rest
          (match parsed with
           | Some target -> target :: acc
           | None -> acc)
  in
  let url_targets = collect_urls 0 [] in
  let host_of_token token =
    (* [user@]host:path or [user@]host/path *)
    let token =
      let len = String.length token in
      let rec strip i =
        if
          i > 0
          && List.mem token.[i - 1] [ '"'; '\''; ','; ')' ]
        then strip (i - 1)
        else i
      in
      String.sub token 0 (strip len)
    in
    if token = "" || token.[0] = '-' || token.[0] = '/'
       || token.[0] = '.'
    then None
    else
      let user, rest =
        match String.index_opt token '@' with
        | Some at ->
            ( true,
              String.sub token (at + 1)
                (String.length token - at - 1) )
        | None -> (false, token)
      in
      let host_end =
        let colon = String.index_opt rest ':' in
        let slash = String.index_opt rest '/' in
        match (colon, slash) with
        | Some c, Some s -> Some (min c s)
        | Some c, None -> Some c
        | None, Some s -> Some s
        | None, None -> None
      in
      match host_end with
      | None -> None
      | Some index ->
          let host = String.sub rest 0 index in
          let separator = rest.[index] in
          let valid_host =
            host <> ""
            && String.for_all
                 (fun c ->
                   (c >= 'a' && c <= 'z')
                   || (c >= '0' && c <= '9')
                   || c = '.' || c = '-')
                 host
            && host.[0] <> '.' && host.[0] <> '-'
          in
          if not valid_host then None
          else if separator = '/' && not user
                  && not (String.contains host '.')
          then None
          else Some (String.lowercase_ascii host)
  in
  let scp_targets =
    split_segments command
    |> List.concat_map (fun segment ->
           let tokens =
             String.split_on_char ' ' segment
             |> List.filter (fun token -> token <> "")
           in
           let rec drop_prefix = function
             | ("sudo" | "doas" | "command") :: rest ->
                 drop_prefix rest
             | "env" :: rest ->
                 drop_prefix
                   (List.filter
                      (fun token ->
                        not (String.contains token '='))
                      rest)
             | tokens -> tokens
           in
           match drop_prefix tokens with
           | ("scp" | "sftp" | "rsync") :: args ->
               List.filter_map host_of_token args
               |> List.map (fun host -> (None, host, None, None))
           | _ -> [])
  in
  url_targets
  @ List.filter
      (fun (_, host, _, _) ->
        not
          (List.exists
             (fun (_, other, _, _) -> other = host)
             url_targets))
      scp_targets

let allowlist_matches (protocol, host, port, path) allowed =
  let allowed = String.lowercase_ascii (String.trim allowed) in
  if allowed = "*" then true
  else if allowed = "" then false
  else
    let with_scheme =
      if contains_sub allowed "://" then allowed
      else "https://" ^ allowed
    in
    match network_targets with_scheme with
    | [ (allowed_protocol, allowed_host, allowed_port, prefix) ]
      ->
        let host_matches =
          if
            String.length allowed_host > 2
            && String.sub allowed_host 0 2 = "*."
          then
            let base =
              String.sub allowed_host 2
                (String.length allowed_host - 2)
            in
            host = base
            || (String.length host > String.length base + 1
                && String.sub host
                     (String.length host - String.length base - 1)
                     (String.length base + 1)
                   = "." ^ base)
          else host = allowed_host
        in
        let prefix =
          match prefix with
          | None | Some "/" -> ""
          | Some prefix ->
              if
                String.length prefix > 1
                && prefix.[String.length prefix - 1] = '/'
              then String.sub prefix 0 (String.length prefix - 1)
              else prefix
        in
        let path = Option.value path ~default:"/" in
        host_matches
        && (match (protocol, allowed_protocol) with
            | None, _ -> true
            | Some protocol, Some allowed_protocol ->
                protocol = allowed_protocol
            | _ -> false)
        && (allowed_port = None || allowed_port = port)
        && (prefix = "" || path = prefix
            || (String.length path > String.length prefix
                && String.sub path 0 (String.length prefix + 1)
                   = prefix ^ "/"))
    | _ -> false

let network_command_allowed group command =
  if get_bool "commandBlacklistEnabled" group = Some false then
    true
  else
    let allowlist =
      get_strings "networkAllowlist" group
      |> List.map (fun value ->
             String.lowercase_ascii (String.trim value))
      |> List.filter (fun value -> value <> "")
      |> List.filteri (fun index _ -> index < 256)
    in
    let targets = network_targets command in
    targets <> []
    && List.for_all
         (fun ((protocol, host, port, _) as target) ->
           if is_private_host host then true
           else if
             (match protocol with
              | Some protocol -> protocol <> "https"
              | None -> false)
             || port <> None
           then false
           else List.exists (allowlist_matches target) allowlist)
         targets

(* rm --help / rm --version as the first argument is a help
   invocation, not a deletion (reference negative lookahead) *)
let help_invocation segment =
  let pattern =
    Str.regexp
      "^[ \t]*\\(sudo[ \t]+\\|doas[ \t]+\\|command[ \t]+\
       \\|env\\([ \t]+[^ \t=]+=[^ \t]+\\)*[ \t]+\\)*\
       \\(rm\\|rmdir\\|unlink\\|shred\\|del\\|erase\\|rd\
       \\|remove-item\\|ri\\)[ \t]+--?\\(help\\|version\\)\\b"
  in
  Str.string_match pattern segment 0

(* Returns (ruleId, rule, category) of the first match. *)
let blacklist_inspect group command =
  if get_bool "commandBlacklistEnabled" group = Some false then
    None
  else
    let normalized = normalize_command command in
    if normalized = "" then None
    else
      let segments = split_segments normalized in
      let masked_segments =
        lazy (split_segments (mask_connection_identity normalized))
      in
      let builtin =
        List.find_map
          (fun (rule_id, rule, category, pattern) ->
            let targets =
              if
                rule_id = "credential-probe"
                || rule_id = "ssh-key-read"
              then Lazy.force masked_segments
              else segments
            in
            let regexp = Str.regexp pattern in
            let matched =
              List.exists
                (fun segment ->
                  (try
                     ignore (Str.search_forward regexp segment 0);
                     true
                   with Not_found -> false)
                  && not
                       (rule_id = "file-delete"
                        && help_invocation segment))
                targets
            in
            if not matched then None
            else if
              rule_id = "external-http"
              && network_command_allowed group normalized
            then None
            else Some (rule_id, rule, category))
          blacklist_rules
      in
      match builtin with
      | Some _ as found -> found
      | None ->
          List.find_map
            (fun custom ->
              let fragment =
                String.lowercase_ascii (String.trim custom)
              in
              if fragment <> "" && contains_sub normalized fragment
              then
                Some
                  ( "custom",
                    String.sub (String.trim custom) 0
                      (min 256
                         (String.length (String.trim custom))),
                    "custom" )
              else None)
            (get_strings "commandBlacklist" group)

(* preferredProtocols (relayCatalog.ts): claude/gemini-named
   groups prefer their native protocol, else responses first *)
let preferred_protocols group_name endpoints =
  let lower = String.lowercase_ascii group_name in
  let priority =
    if contains_sub lower "claude" then
      [ "anthropic"; "openai-response"; "openai"; "gemini" ]
    else if contains_sub lower "gemini" then
      [ "gemini"; "openai-response"; "openai"; "anthropic" ]
    else [ "openai-response"; "openai"; "anthropic"; "gemini" ]
  in
  List.filter (fun protocol -> List.mem protocol endpoints) priority

let catalog_model provider model =
  match get "capabilityCatalog" provider with
  | Some catalog -> (
      match get "data" catalog with
      | Some (Json.Array models) ->
          List.find_opt
            (fun entry ->
              get_string "model_name" entry = Some model)
            models
      | _ -> None)
  | None -> None

(* resolveModelProtocol: model_auto picks from the catalog
   model's supported_endpoint_types (falling back to the
   group's), fixed mode is the group protocol *)
let effective_protocol provider group model =
  if
    get_string_default "responseProtocolMode" "fixed" group
    <> "model_auto"
  then group_protocol group
  else
    let supported =
      match catalog_model provider model with
      | Some entry ->
          get_strings "supported_endpoint_types" entry
      | None -> get_strings "supportedEndpointTypes" group
    in
    match
      preferred_protocols
        (get_string_default "catalogGroupName"
           (get_string_default "name" "" group)
           group)
        supported
    with
    | first :: _ -> first
    | [] -> group_protocol group

(* inbound wire protocol from the request path; None when the
   path carries no protocol signal (fall back to group) *)
let inbound_protocol rest =
  let path = "/" ^ String.concat "/" rest in
  if contains_sub path "/messages" then Some "anthropic"
  else if contains_sub path "generateContent" then Some "gemini"
  else if contains_sub path "/responses" then
    Some "openai-response"
  else if contains_sub path "/chat/completions" then Some "openai"
  else if Filename.check_suffix path "/chat" then Some "cohere"
  else if
    contains_sub path "/images/generations"
    || contains_sub path "/images/edits"
  then Some "openai"
  else None

let percent_decode text =
  let buf = Buffer.create (String.length text) in
  let len = String.length text in
  let rec go i =
    if i < len then begin
      if
        text.[i] = '%' && i + 2 < len
        && (match
              int_of_string_opt
                ("0x" ^ String.sub text (i + 1) 2)
            with
            | Some code ->
                Buffer.add_char buf (Char.chr code);
                true
            | None -> false)
      then go (i + 3)
      else begin
        Buffer.add_char buf text.[i];
        go (i + 1)
      end
    end
  in
  go 0;
  Buffer.contents buf

let encode_path_segment text =
  let buf = Buffer.create (String.length text) in
  String.iter
    (fun c ->
      if
        (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || List.mem c
             [ '-'; '_'; '.'; '~'; ':'; '@'; '!'; '$'; '&'; '\'';
               '('; ')'; '*'; '+'; ','; ';'; '=' ]
      then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c)))
    text;
  Buffer.contents buf

(* Inbound query is rebuilt without credential parameters:
   a client ?key=... must never leak upstream or collide
   with the gateway's own google query key. *)
let filter_query query =
  if query = "" then ""
  else
    String.split_on_char '&' query
    |> List.filter (fun pair ->
           let name =
             match String.index_opt pair '=' with
             | Some index -> String.sub pair 0 index
             | None -> pair
           in
           not
             (List.mem
                (String.lowercase_ascii (percent_decode name))
                [ "key"; "api_key"; "apikey"; "api-key";
                  "access_token"; "token"; "auth"; "password";
                  "secret" ]))
    |> String.concat "&"

(* Inbound headers are rebuilt from a whitelist: Cookie and
   other client credentials never pass through. Auth headers
   are appended after and win the dedup. *)
let inbound_pass_headers headers =
  let allowed =
    [ "content-type"; "accept"; "user-agent"; "anthropic-beta";
      "openai-beta"; "x-session-affinity"; "x-session-id";
      "x-parent-session-id"; "http-referer"; "x-title" ]
  in
  List.filter
    (fun (name, _) ->
      List.mem (String.lowercase_ascii name) allowed)
    headers

(* relayResponseHeaders whitelist *)
let response_pass_headers headers =
  let allowed =
    [ "content-type"; "cache-control"; "retry-after";
      "retry-after-ms"; "x-request-id"; "request-id";
      "openai-processing-ms"; "x-ratelimit-limit-requests";
      "x-ratelimit-limit-tokens"; "x-ratelimit-remaining-requests";
      "x-ratelimit-remaining-tokens"; "x-ratelimit-reset-requests";
      "x-ratelimit-reset-tokens" ]
  in
  List.filter
    (fun (name, _) ->
      let lower = String.lowercase_ascii name in
      List.mem lower allowed
      || (String.length lower > 20
          && String.sub lower 0 20 = "anthropic-ratelimit-"))
    headers

(* Free-channel delayed retry (executeWithFreeChannelRetry):
   429/502/503/504, delays [2,5,10]s, Retry-After capped
   at 10s. *)
let free_retry_delay headers retry_index =
  let capped seconds =
    min 10.0 (max 0.0 seconds)
  in
  match header_value headers "retry-after" with
  | Some value -> (
      match float_of_string_opt (String.trim value) with
      | Some seconds when seconds > 0.0 -> capped seconds
      | _ -> (
          match header_value headers "retry-after-ms" with
          | Some value -> (
              match float_of_string_opt (String.trim value) with
              | Some ms when ms > 0.0 -> capped (ms /. 1000.0)
              | _ ->
                  [| 2.0; 5.0; 10.0 |].(min retry_index 2))
          | None -> [| 2.0; 5.0; 10.0 |].(min retry_index 2)))
  | None -> (
      match header_value headers "retry-after-ms" with
      | Some value -> (
          match float_of_string_opt (String.trim value) with
          | Some ms when ms > 0.0 -> capped (ms /. 1000.0)
          | _ -> [| 2.0; 5.0; 10.0 |].(min retry_index 2))
      | None -> [| 2.0; 5.0; 10.0 |].(min retry_index 2))

(* Image protocol translation (reference
   imageProtocols.ts selectImageGenerationProtocol +
   runGeminiChatCompletions / runGeminiGenerateContent /
   runAsyncVideoImageGeneration +
   extractImagesFromUnknown): an OpenAI-shaped
   /images/generations request for a gemini-*-image-preview
   or nano_banana model (or a provider whose
   image.defaultProtocol / image.protocols select a
   translated protocol) is translated upstream and the
   result normalized back to the OpenAI images shape. *)
let is_gemini_image_preview_model model =
  let lower = String.lowercase_ascii model in
  let prefix = "gemini-" and suffix = "-image-preview" in
  let len = String.length lower in
  len > String.length prefix + String.length suffix
  && String.sub lower 0 (String.length prefix) = prefix
  && Filename.check_suffix lower suffix
  &&
  let middle =
    String.sub lower (String.length prefix)
      (len - String.length prefix - String.length suffix)
  in
  String.for_all
    (fun c ->
      (c >= 'a' && c <= 'z')
      || (c >= '0' && c <= '9')
      || c = '_' || c = '.' || c = '-')
    middle

(* isAsyncGeminiImageModel:
   ^nano_banana(?:_[\w-]+)?(?:-\dK)?$ case-insensitive *)
let is_async_gemini_image_model model =
  let lower = String.lowercase_ascii model in
  let prefix = "nano_banana" in
  let len = String.length lower in
  if
    len < String.length prefix
    || String.sub lower 0 (String.length prefix) <> prefix
  then false
  else
    let rest =
      String.sub lower (String.length prefix)
        (len - String.length prefix)
    in
    if rest = "" then true
    else if rest.[0] = '_' then
      String.length rest > 1
      && String.for_all
           (fun c ->
             (c >= 'a' && c <= 'z')
             || (c >= '0' && c <= '9')
             || c = '_' || c = '-')
           (String.sub rest 1 (String.length rest - 1))
    else
      String.length rest = 3
      && rest.[0] = '-'
      && rest.[1] >= '0' && rest.[1] <= '9'
      && rest.[2] = 'k'

let should_use_gemini_generate_content base =
  contains_sub (String.lowercase_ascii base)
    "generativelanguage.googleapis.com"
  && not (Filename.check_suffix base "/openai")

(* geminiNativeBaseUrl: strip /models and /openai tails,
   /v1 becomes /v1beta, otherwise append /v1beta *)
let gemini_native_base_url base =
  let strip_suffix suffix text =
    if Filename.check_suffix text suffix then
      String.sub text 0 (String.length text - String.length suffix)
    else text
  in
  let base =
    base |> strip_suffix "/" |> strip_suffix "/models"
    |> strip_suffix "/openai"
  in
  if Filename.check_suffix base "/v1beta" then base
  else if Filename.check_suffix base "/v1" then
    strip_suffix "/v1" base ^ "/v1beta"
  else base ^ "/v1beta"

(* Some protocol when the image generation request must be
   translated; None passes through as OpenAI images.
   Selection order mirrors selectImageGenerationProtocol:
   defaultProtocol, async model, Gemini preview model,
   openaiImages, then configured[0]. *)
let image_generation_protocol provider model base =
  let image = Option.value (get "image" provider) ~default:Json.Null in
  let configured =
    List.filter
      (fun protocol -> protocol <> "openaiImageEdits")
      (get_strings "protocols" image)
  in
  let allowed protocol =
    configured = [] || List.mem protocol configured
  in
  let translated = function
    | ("geminiGenerateContent" | "geminiChatCompletions"
      | "deepkeyAsyncVideos") as protocol ->
        Some protocol
    | _ -> None
  in
  let gemini_choice () =
    if
      should_use_gemini_generate_content base
      && allowed "geminiGenerateContent"
    then Some "geminiGenerateContent"
    else if allowed "geminiChatCompletions" then
      Some "geminiChatCompletions"
    else if allowed "geminiGenerateContent" then
      Some "geminiGenerateContent"
    else None
  in
  match get_string "defaultProtocol" image with
  | Some protocol when protocol <> "openaiImageEdits" && allowed protocol
    ->
      translated protocol
  | _ ->
      if is_async_gemini_image_model model && allowed "deepkeyAsyncVideos"
      then Some "deepkeyAsyncVideos"
      else if is_gemini_image_preview_model model then
        match gemini_choice () with
        | Some _ as choice -> choice
        | None ->
            if allowed "openaiImages" then None
            else
              (match configured with
               | first :: _ -> translated first
               | [] -> None)
      else if allowed "openaiImages" then None
      else
        match configured with
        | first :: _ -> translated first
        | [] -> None

(* (url, body, protocol) for a translated image
   request, or None to pass the request through unchanged
   (no prompt to translate) *)
let image_translation provider model base body =
  match image_generation_protocol provider model base with
  | None -> None
  | Some protocol -> (
      match Json.parse body with
      | Ok json -> (
          match get_string "prompt" json with
          | Some prompt when prompt <> "" ->
              if protocol = "deepkeyAsyncVideos" then
                (* runAsyncVideoImageGeneration submit body:
                   size/n/response_format options with the
                   reference defaults *)
                let string_option name default =
                  match get_string name json with
                  | Some value when String.trim value <> "" -> value
                  | _ -> default
                in
                Some
                  ( base
                    ^ (if Filename.check_suffix base "/v1" then
                         "/videos"
                       else "/v1/videos"),
                    Json.to_string
                      (Json.Object
                         [
                           ("model", Json.String model);
                           ("prompt", Json.String prompt);
                           ( "size",
                             Json.String
                               (string_option "size" "1024x1024") );
                           ( "n",
                             num_float
                               (Option.value (get_float "n" json)
                                  ~default:1.0) );
                           ( "response_format",
                             Json.String
                               (string_option "response_format" "url")
                           );
                         ]),
                    protocol )
              else if protocol = "geminiGenerateContent" then
                Some
                  ( gemini_native_base_url base ^ "/models/"
                    ^ encode_path_segment model
                    ^ ":generateContent",
                    Json.to_string
                      (Json.Object
                         [
                           ( "contents",
                             Json.Array
                               [
                                 Json.Object
                                   [
                                     ( "parts",
                                       Json.Array
                                         [
                                           Json.Object
                                             [
                                               ( "text",
                                                 Json.String prompt
                                               );
                                             ];
                                         ] );
                                   ];
                               ] );
                           ( "generationConfig",
                             Json.Object
                               [
                                 ( "responseModalities",
                                   strings_json [ "TEXT"; "IMAGE" ]
                                 );
                               ] );
                         ]),
                    protocol )
              else
                Some
                  ( base
                    ^ (if Filename.check_suffix base "/v1" then
                         "/chat/completions"
                       else "/v1/chat/completions"),
                    Json.to_string
                      (Json.Object
                         [
                           ("model", Json.String model);
                           ( "messages",
                             Json.Array
                               [
                                 Json.Object
                                   [
                                     ("role", Json.String "user");
                                     ( "content",
                                       Json.Array
                                         [
                                           Json.Object
                                             [
                                               ( "type",
                                                 Json.String "text" );
                                               ( "text",
                                                 Json.String prompt );
                                             ];
                                         ] );
                                   ];
                               ] );
                           ( "modalities",
                             strings_json [ "text"; "image" ] );
                         ]),
                    protocol )
          | _ -> None)
      | Error _ -> None)

(* extractUrlValue: bare http(s)/data:image values, else
   every such URL embedded in the text *)
let extract_image_urls text =
  let trimmed = String.trim text in
  let lower = String.lowercase_ascii trimmed in
  if
    String.length lower >= 11
    && String.sub lower 0 11 = "data:image/"
    || String.length lower >= 7
       && String.sub lower 0 7 = "http://"
    || String.length lower >= 8
       && String.sub lower 0 8 = "https://"
  then [ trimmed ]
  else begin
    let len = String.length text in
    let lower_text = String.lowercase_ascii text in
    let starts_at index needle =
      index + String.length needle <= len
      && String.sub lower_text index (String.length needle)
         = needle
    in
    let rec scan index acc =
      if index >= len then List.rev acc
      else if
        starts_at index "https://" || starts_at index "http://"
        || starts_at index "data:image/"
      then begin
        let stop = ref index in
        while
          !stop < len
          && not
               (List.mem text.[!stop]
                  [ ' '; '\t'; '\n'; '\r'; '\''; '"'; '<'; '>';
                    ')' ])
        do
          incr stop
        done;
        scan !stop (String.sub text index (!stop - index) :: acc)
      end
      else scan (index + 1) acc
    in
    scan 0 []
  end

(* normalizeImageData + extractImagesFromUnknown, emitted in
   the OpenAI images shape ({url} / {b64_json}) *)
let extract_image_data json =
  let found = ref [] in
  let push entry = found := entry :: !found in
  let push_url url =
    push (Json.Object [ ("url", Json.String url) ])
  in
  let rec visit = function
    | Json.String text ->
        List.iter push_url (extract_image_urls text)
    | Json.Array items -> List.iter visit items
    | Json.Object _ as record ->
        let b64 =
          match get_string "b64_json" record with
          | Some _ as value -> value
          | None -> (
              match get_string "b64Json" record with
              | Some _ as value -> value
              | None -> get_string "data" record)
        in
        let raw_url =
          match get_string "url" record with
          | Some _ as value -> value
          | None -> get_string "image_url" record
        in
        let url =
          match raw_url with
          | Some url
            when not
                   (String.length url >= 5
                   && String.lowercase_ascii (String.sub url 0 5)
                      = "data:") ->
              Some url
          | _ -> None
        in
        (match (url, b64) with
         | None, None -> ()
         | _ ->
             let fields =
               (match url with
                | Some url -> [ ("url", Json.String url) ]
                | None -> [])
               @ (match b64 with
                  | Some b64 -> [ ("b64_json", Json.String b64) ]
                  | None -> [])
               @
               match
                 match get_string "revised_prompt" record with
                 | Some _ as value -> value
                 | None -> get_string "revisedPrompt" record
               with
               | Some revised ->
                   [ ("revised_prompt", Json.String revised) ]
               | None -> []
             in
             push (Json.Object fields));
        (match get "image_url" record with
         | Some (Json.String url) ->
             List.iter push_url (extract_image_urls url)
         | Some nested -> (
             match get_string "url" nested with
             | Some url -> List.iter push_url (extract_image_urls url)
             | None -> ())
         | None -> ());
        let inline =
          match get "inlineData" record with
          | Some _ as value -> value
          | None -> get "inline_data" record
        in
        (match inline with
         | Some inline -> (
             match get_string "data" inline with
             | Some data ->
                 push
                   (Json.Object [ ("b64_json", Json.String data) ])
             | None -> ())
         | None -> ());
        let file_data =
          match get "fileData" record with
          | Some _ as value -> value
          | None -> get "file_data" record
        in
        (match file_data with
         | Some file_data -> (
             match
               match get_string "fileUri" file_data with
               | Some _ as value -> value
               | None -> get_string "file_uri" file_data
             with
             | Some uri -> push_url uri
             | None -> ())
         | None -> ());
        List.iter
          (fun key ->
            match get key record with
            | Some nested -> visit nested
            | None -> ())
          [ "content"; "parts"; "candidates"; "message";
            "images"; "output"; "result" ]
    | _ -> ()
  in
  (* geminiChatCompletions: choices[].message first, then the
     whole body (uniqueImageData dedups by url/b64) *)
  (match get "choices" json with
   | Some (Json.Array choices) ->
       List.iter
         (fun choice ->
           match get "message" choice with
           | Some message -> visit message
           | None -> ())
         choices
   | _ -> ());
  visit json;
  let seen = ref [] in
  List.rev !found
  |> List.filter (fun entry ->
         let key =
           match get_string "url" entry with
           | Some _ as value -> value
           | None -> get_string "b64_json" entry
         in
         match key with
         | Some key when not (List.mem key !seen) ->
             seen := key :: !seen;
             true
         | _ -> false)

(* normalized OpenAI images result for a translated Gemini
   response body; None when the body is not JSON *)
let normalize_gemini_image_body text =
  match Json.parse text with
  | Ok json ->
      Some
        (Json.to_string
           (Json.Object
              [
                ( "created",
                  num_int (int_of_float (Unix.gettimeofday ())) );
                ("data", Json.Array (extract_image_data json));
              ]))
  | Error _ -> None

(* errorText: error.message, else error, else message *)
let image_error_text json =
  match get "error" json with
  | Some error -> (
      match get_string "message" error with
      | Some message -> message
      | None -> (
          match error with
          | Json.String message -> message
          | _ -> Option.value (get_string "message" json) ~default:""))
  | None -> Option.value (get_string "message" json) ~default:""

(* readJson: unparseable bodies become {error: text} *)
let image_read_json text =
  match Json.parse text with
  | Ok json -> json
  | Error _ ->
      Json.Object
        [ ("error", Json.String (if text = "" then "empty upstream body" else text)) ]

let buffer_upstream_body up =
  let buffer = Buffer.create 8192 in
  let chunk = Bytes.create 16384 in
  (try
     while true do
       let count = read_upstream up chunk 0 16384 in
       if count = 0 then raise End_of_file;
       Buffer.add_subbytes buffer chunk 0 count
     done
   with
   | End_of_file -> ()
   | Upstream_error _ as error ->
       close_upstream up;
       raise error);
  Buffer.contents buffer

(* runAsyncVideoImageGeneration after a 2xx submit: task_id
   (else id) is required, then pollAsyncImageTask GETs
   /videos/<task> every 2s for up to 300s until completed /
   succeeded / success; failed / error / cancelled /
   canceled and query failures surface the reference error
   text (400, or 504 when it reads as a timeout, matching
   imageRequestErrorResponse). Returns (status, body). *)
let async_image_result ~submit_url ~headers ~query_key ~submit_status
    submitted_text =
  let submitted = image_read_json submitted_text in
  let task_id =
    match get_string "task_id" submitted with
    | Some _ as value -> value
    | None -> get_string "id" submitted
  in
  match task_id with
  | None | Some "" ->
      ( 502,
        Json.to_string
          (Json.Object
             [
               ( "error",
                 Json.String "Async image API returned no task id" );
               ("statusCode", num_int submit_status);
               ("endpoint", Json.String "videos");
               ("raw", submitted);
             ]) )
  | Some task_id ->
      let poll_url =
        submit_url ^ "/" ^ uri_encode_component task_id
        ^
        match query_key with
        | Some query_key ->
            "?key=" ^ uri_encode_component query_key
        | None -> ""
      in
      let deadline = Unix.gettimeofday () +. 300.0 in
      let last = ref (Json.Object []) in
      let error_result message =
        let lower = String.lowercase_ascii message in
        if contains_sub lower "timed out" || contains_sub lower "timeout"
        then
          ( 504,
            Json.to_string
              (Json.Object
                 [ ("error", Json.String "Image request timed out") ]) )
        else
          ( 400,
            Json.to_string
              (Json.Object [ ("error", Json.String message) ]) )
      in
      let rec poll () =
        if Unix.gettimeofday () >= deadline then
          let message = image_error_text !last in
          error_result
            (if message <> "" then message
             else "Async image task timed out")
        else begin
          Unix.sleepf 2.0;
          match
            try
              Ok
                (upstream_attempt ~timeout:0 ~meth:"GET" ~url:poll_url
                   ~headers ~body:"")
            with
            | End_of_file -> Error "upstream closed"
            | Upstream_error message -> Error message
            | Unix.Unix_error (error, _, _) ->
                Error (Unix.error_message error)
          with
          | Error message -> error_result message
          | Ok up ->
              let status = up.status in
              let text = buffer_upstream_body up in
              close_upstream up;
              let body = image_read_json text in
              last := body;
              if status < 200 || status >= 300 then
                let message = image_error_text body in
                error_result
                  (if message <> "" then message
                   else
                     Printf.sprintf
                       "Async image task query failed (%d)" status)
              else
                let task_status =
                  String.lowercase_ascii
                    (get_string_default "status" "" body)
                in
                if
                  List.mem task_status
                    [ "completed"; "succeeded"; "success" ]
                then
                  (* normalizeAsyncImageTask: extracted images
                     plus the top-level url, deduped by
                     extract_image_data; created from
                     created_at / created when present *)
                  let created =
                    match get_float "created_at" body with
                    | Some _ as value -> value
                    | None -> get_float "created" body
                  in
                  ( 200,
                    Json.to_string
                      (Json.Object
                         [
                           ( "created",
                             num_int
                               (match created with
                                | Some value -> int_of_float value
                                | None ->
                                    int_of_float
                                      (Unix.gettimeofday ())) );
                           ( "data",
                             Json.Array (extract_image_data body) );
                         ]) )
                else if
                  List.mem task_status
                    [ "failed"; "error"; "cancelled"; "canceled" ]
                then
                  let message = image_error_text body in
                  error_result
                    (if message <> "" then message
                     else "Async image task failed: " ^ task_status)
                else poll ()
        end
      in
      poll ()

(* ---- canonical cross-protocol translation slice:
   Anthropic Messages inbound -> OpenAI Chat upstream
   (reference relayProtocolGateway.ts
   anthropicRequestToCanonical + canonicalToChat +
   chatResponseToCanonical + canonicalResultToAnthropic +
   translateCanonicalEventsToAnthropic /
   chatChunkToCanonicalEvents, with repairCanonicalToolPairs,
   anthropicBudgetToEffort, sanitizeResponsesEffort,
   chatToolChoice, parseContent / contentText /
   contentValueToText / normalizedFunctionArguments /
   parseArguments). Other canonical pairs (Responses / Chat /
   Anthropic / Gemini remaining directions) are not
   translated yet and keep the existing refusals /
   passthrough. ---- *)

type a2c_part =
  (* text, cache_control, annotations: citation objects
     carried verbatim from Chat text parts, Responses
     input_text / output_text parts (url_citation /
     file_citation / ...) and Anthropic text blocks
     (native citations array: char_location /
     page_location / content_block_location /
     search_result_location / web_search_result_location);
     Chat and Responses re-emit them as annotations, the
     Anthropic emit restores native-shaped elements to the
     text block citations array and appends a visible
     citation line for the rest, Gemini restores
     Gemini-shaped elements (citationMetadata
     citationSources: startIndex / endIndex / uri / title /
     license / publicationDate, no type) to the contents
     item citationMetadata and appends a visible citation
     line for the rest instead of dropping them silently *)
  | A2c_text of string * Json.t option * Json.t list
  (* refusal: assistant refusal text, cache_control.
     Chat and Responses spell it {type:refusal,
     refusal:text} on assistant messages; Anthropic and
     Gemini have no refusal spelling, so those emits carry
     it as plain visible text instead of dropping it *)
  | A2c_refusal of string * Json.t option
  | A2c_image of string * Json.t option
  (* audio: data URI (audio/wav, audio/mp3, ...) or URL,
     cache_control. Chat/Responses spell it input_audio
     {data, format}, Gemini inlineData; Anthropic Messages
     has no audio spelling, so that emit degrades to a
     visible placeholder instead of dropping it silently *)
  | A2c_audio of string * Json.t option
  (* video: data URI (video/mp4, ...) or URL, cache_control.
     Chat spells it video_url {url}, Gemini inlineData /
     fileData; Responses and Anthropic Messages have no
     video spelling, so those emits degrade to a visible
     placeholder instead of dropping it silently *)
  | A2c_video of string * Json.t option
  (* document/PDF: url or data URI, filename, cache_control,
     context, citations enabled (Anthropic document fields;
     context rides other wires as a text block before the
     file, citations only has an Anthropic spelling) *)
  | A2c_document of
      string * string option * Json.t option * string option
      * bool option
  (* search result: source, title, cache_control, nested
     text blocks (text, citations verbatim in the same
     canonical annotation shape as A2c_text). Anthropic
     spells it {type:search_result, source, title,
     content:[{type:text, text, citations}]} and it also
     nests inside tool_result content; the Anthropic emit
     restores that structure natively, Chat/Responses
     flatten it to text parts carrying the nested
     citations as annotations, Gemini and plain-text wires
     read it out as visible source/citation lines *)
  | A2c_search_result of
      string option * string option * Json.t option
      * (string * Json.t list) list
  (* web search result: tool_use_id, cache_control, content
     verbatim (a web_search_result list {url, title,
     encrypted_content, page_age} or one
     web_search_tool_result_error {error_code} object).
     Anthropic spells it {type:web_search_tool_result,
     tool_use_id, content} after a server_tool_use block;
     the Anthropic emit restores it natively, Chat/Responses
     flatten it to source-line text parts carrying each
     result object verbatim as an annotation (so
     encrypted_content/page_age survive), Gemini and
     plain-text wires read it out as visible source lines
     with page_age/encrypted_content shown rather than
     dropped; tool_use_id has no non-Anthropic spelling *)
  | A2c_web_search_result of
      string option * Json.t option * Json.t option
  (* web fetch result: tool_use_id, cache_control, content
     verbatim (one web_fetch_result object {url,
     retrieved_at, content: document block} or one
     web_fetch_tool_result_error {error_code} object).
     Anthropic spells it {type:web_fetch_tool_result,
     tool_use_id, content} after a server_tool_use block;
     the Anthropic emit restores it natively, Chat/Responses
     flatten it to a source-line + fetched-document text
     part carrying the content object verbatim as an
     annotation (so retrieved_at and the nested document
     source/title/context/citations survive), Gemini and
     plain-text wires read it out visibly with
     retrieved_at and the document fields shown rather than
     dropped; tool_use_id has no non-Anthropic spelling *)
  | A2c_web_fetch_result of
      string option * Json.t option * Json.t option
  (* code execution result: block type, tool_use_id,
     cache_control, content verbatim (one
     code_execution_result / encrypted_code_execution_result
     {stdout or encrypted_stdout, stderr, return_code,
     content: output file references} object, the bash_
     spellings of the same, a text_editor_code_execution_
     view/create/str_replace result object, or one
     *_code_execution_tool_result_error {error_code}
     object). Anthropic spells it {type:
     code_execution_tool_result |
     bash_code_execution_tool_result |
     text_editor_code_execution_tool_result, tool_use_id,
     content} after a server_tool_use block; the Anthropic
     emit restores the same block type natively,
     Chat/Responses flatten it to a result-line + stdout/
     stderr text part carrying the content object verbatim
     as an annotation (so encrypted_stdout, return_code
     and the output file references survive), Gemini and
     plain-text wires read it out visibly with every field
     shown rather than dropped; tool_use_id has no
     non-Anthropic spelling *)
  | A2c_code_execution_result of
      string * string option * Json.t option * Json.t option
  (* tool search result: tool_use_id, cache_control,
     content verbatim (one tool_search_tool_search_result
     object {tool_references: [{type:tool_reference,
     tool_name}]} or one tool_search_tool_result_error
     {error_code} object). Anthropic spells it {type:
     tool_search_tool_result, tool_use_id, content} after
     a server_tool_use block; the Anthropic emit restores
     it natively, Chat/Responses flatten it to a
     tool-name-line text part carrying the content object
     verbatim as an annotation (so every tool_reference
     survives), Gemini and plain-text wires read it out
     visibly with the tool names shown rather than
     dropped; tool_use_id has no non-Anthropic spelling.
     Other server tool results are not carried yet *)
  | A2c_tool_search_result of
      string option * Json.t option * Json.t option
  (* server tool use: id, name, cache_control, input
     verbatim (nested object untouched). Anthropic spells
     it {type:server_tool_use, id, name, input} before the
     matching *_tool_result block (web_search /
     web_fetch / code_execution / tool_search / ...);
     it is not a
     client tool call, so it never joins a2c_tool_calls
     (no repair pairing, no upstream re-execution). The
     Anthropic emit restores it natively, Chat/Responses
     flatten it to a visible text part carrying the whole
     block verbatim as an annotation (id/name/input all
     survive), Gemini and plain-text wires read it out
     as a visible line with id and input shown *)
  | A2c_server_tool_use of
      string option * string option * Json.t option
      * Json.t option

type a2c_tool_call = {
  a2c_id : string;
  a2c_name : string;
  a2c_arguments : string;
}

type a2c_message = {
  a2c_role : string;
  a2c_parts : a2c_part list;
  a2c_tool_call_id : string option;
  a2c_tool_calls : a2c_tool_call list;
}

let a2c_uuid () =
  let hex = secure_random_hex 16 in
  Printf.sprintf "%s-%s-%s-%s-%s" (String.sub hex 0 8)
    (String.sub hex 8 4) (String.sub hex 12 4)
    (String.sub hex 16 4) (String.sub hex 20 12)

(* finiteNumber: only real JSON numbers *)
let a2c_number json =
  match json with
  | Some (Json.Number text) -> (
      match float_of_string_opt text with
      | Some value
        when classify_float value <> FP_nan
             && classify_float value <> FP_infinite ->
          Some value
      | _ -> None)
  | _ -> None

let a2c_field_number name json = a2c_number (get name json)

(* JS truthiness for a parsed JSON value (jsonValue result) *)
let a2c_truthy = function
  | None | Some Json.Null | Some (Json.Bool false) -> false
  | Some (Json.String "") -> false
  | Some (Json.Number text) ->
      (match float_of_string_opt text with
       | Some value -> value <> 0.0
       | None -> false)
  | Some _ -> true

(* String(value) for the scalar shapes a message content can
   carry; objects stringify as in JS *)
let rec a2c_js_string = function
  | Json.String text -> text
  | Json.Number text -> text
  | Json.Bool value -> if value then "true" else "false"
  | Json.Null -> "null"
  | Json.Object _ -> "[object Object]"
  | Json.Array items ->
      String.concat ","
        (List.map
           (function Json.Null -> "" | item -> a2c_js_string item)
           items)

let a2c_normalized_arguments value =
  let trimmed = String.trim value in
  if trimmed = "" then "{}" else trimmed

(* parseArguments: object result, {input: raw} on parse
   failure, {} for a parsed non-object *)
let a2c_parse_arguments value =
  match Json.parse value with
  | Ok (Json.Object _ as json) -> json
  | Ok _ -> Json.Object []
  | Error _ -> Json.Object [ ("input", Json.String value) ]

(* Anthropic native text-citation shapes (the citations
   array on an assistant text block); every other
   annotation shape (url_citation / file_citation / ...)
   has no Anthropic spelling *)
let a2c_is_anthropic_citation annotation =
  List.mem (get_string "type" annotation)
    [ Some "char_location"; Some "page_location";
      Some "content_block_location";
      Some "search_result_location";
      Some "web_search_result_location" ]

(* annotations + native citations arrays on a text part,
   verbatim (no field dropped, order kept); absent or
   non-array means none. A document block's citations
   {enabled} object is not an array and never lands here:
   document blocks parse through a2c_document_of_json. *)
let a2c_annotations_of item =
  let array_field name =
    match get name item with
    | Some (Json.Array items) -> items
    | _ -> []
  in
  array_field "annotations" @ array_field "citations"

(* split canonical annotations into Anthropic-native
   citations and the rest, order kept in both *)
let a2c_partition_citations annotations =
  List.partition a2c_is_anthropic_citation annotations

(* Gemini native citation shape: one citationMetadata
   citationSources element (startIndex / endIndex / uri /
   title / license / publicationDate). It carries no type
   and none of the Chat/Responses/Anthropic annotation
   fields (url / file_id / cited_text), which is what
   tells it apart in the canonical annotations list; the
   object itself rides verbatim, no field dropped *)
let a2c_is_gemini_citation annotation =
  match annotation with
  | Json.Object _ ->
      get "type" annotation = None
      && get "url" annotation = None
      && get "file_id" annotation = None
      && get "cited_text" annotation = None
      && List.exists
           (fun name -> get name annotation <> None)
           [ "startIndex"; "endIndex"; "uri"; "title";
             "license"; "publicationDate" ]
  | _ -> false

(* split canonical annotations into Gemini-native
   citation sources and the rest, order kept in both *)
let a2c_partition_gemini_citations annotations =
  List.partition a2c_is_gemini_citation annotations

(* citationMetadata.citationSources on a Gemini candidate,
   verbatim (every field kept, order kept); absent
   metadata, absent/non-array citationSources, or an empty
   array means none, and non-object elements are skipped
   rather than crashing the parse *)
let a2c_gemini_citations_of candidate =
  match get "citationMetadata" candidate with
  | Some metadata -> (
      match get "citationSources" metadata with
      | Some (Json.Array sources) ->
          List.filter
            (function Json.Object _ -> true | _ -> false)
            sources
      | _ -> [])
  | None -> []

(* web_search_tool_result content shapes: a list of
   web_search_result objects, or one
   web_search_tool_result_error object; both ride verbatim
   in canonical form *)
let a2c_web_search_result_items content =
  match content with
  | Some (Json.Array items) -> items
  | _ -> []

let a2c_web_search_result_error content =
  match content with
  | Some (Json.Object _ as error)
    when get_string "type" error
         = Some "web_search_tool_result_error"
         || get_string "error_code" error <> None ->
      Some error
  | _ -> None

(* result objects (or the error object) as canonical
   annotations, verbatim: encrypted_content/page_age/
   error_code and any unknown field survive wires that
   carry annotations *)
let a2c_web_search_result_annotations content =
  match a2c_web_search_result_error content with
  | Some error -> [ error ]
  | None -> a2c_web_search_result_items content

(* web_fetch_tool_result content shapes: one
   web_fetch_result object {url, retrieved_at, content:
   document block}, or one web_fetch_tool_result_error
   object; both ride verbatim in canonical form *)
let a2c_web_fetch_result_error content =
  match content with
  | Some (Json.Object _ as error)
    when get_string "type" error
         = Some "web_fetch_tool_result_error"
         || (get_string "type" error
             <> Some "web_fetch_result"
             && get_string "error_code" error <> None) ->
      Some error
  | _ -> None

(* the content object (result or error) as a canonical
   annotation, verbatim: retrieved_at, the nested document
   block and any unknown field survive wires that carry
   annotations *)
let a2c_web_fetch_result_annotations content =
  match content with
  | Some (Json.Object _ as object_) -> [ object_ ]
  | _ -> []

(* nested document block of a web_fetch_result, if any *)
let a2c_web_fetch_document content =
  match content with
  | Some object_ -> (
      match get "content" object_ with
      | Some (Json.Object _ as document) -> Some document
      | _ -> None)
  | None -> None

let a2c_web_fetch_nonempty = function
  | Some text when text <> "" -> Some text
  | _ -> None

(* fetched page text: a text document block, or a document
   whose source is {type:text, media_type, data} *)
let a2c_web_fetch_document_text document =
  match document with
  | Some document
    when get_string "type" document = Some "text" ->
      a2c_web_fetch_nonempty (get_string "text" document)
  | Some document -> (
      match get "source" document with
      | Some source
        when get_string "type" source = Some "text" ->
          a2c_web_fetch_nonempty (get_string "data" source)
      | _ -> None)
  | None -> None

(* plain source line for the fetched page: document title
   and url only, the remaining fields ride the annotation *)
let a2c_web_fetch_result_line content =
  let title =
    match a2c_web_fetch_document content with
    | Some document ->
        a2c_web_fetch_nonempty (get_string "title" document)
    | None -> None
  in
  let url =
    match content with
    | Some object_ ->
        a2c_web_fetch_nonempty (get_string "url" object_)
    | None -> None
  in
  match (title, url) with
  | Some title, Some url ->
      "[Source: " ^ title ^ " (" ^ url ^ ")]"
  | Some title, None -> "[Source: " ^ title ^ "]"
  | None, Some url -> "[Source: " ^ url ^ "]"
  | None, None -> "[Web fetch]"

let a2c_web_fetch_result_error_line error =
  match get_string "error_code" error with
  | Some code when code <> "" ->
      let extra =
        List.exists
          (fun (name, _) ->
            name <> "type" && name <> "error_code")
          (fields_of error)
      in
      "[Web fetch error: " ^ code ^ "]"
      ^ if extra then " " ^ Json.to_string error else ""
  | _ -> "[Web fetch error: " ^ Json.to_string error ^ "]"

(* source line, document context and fetched text only;
   retrieved_at and the nested document fields ride the
   annotation separately (structured emits, result text).
   A non-text document (base64/url/file source) reads out
   as a placeholder, its source riding the annotation. A
   non-object content (tolerated shape) reads out verbatim
   rather than vanishing. *)
let a2c_web_fetch_result_plain_text content =
  match a2c_web_fetch_result_error content with
  | Some error -> a2c_web_fetch_result_error_line error
  | None -> (
      match content with
      | Some (Json.Object _) ->
          let document = a2c_web_fetch_document content in
          let context =
            match document with
            | Some document ->
                a2c_web_fetch_nonempty
                  (get_string "context" document)
            | None -> None
          in
          let body =
            match a2c_web_fetch_document_text document with
            | Some text -> Some text
            | None -> (
                match document with
                | Some document -> (
                    match get "source" document with
                    | Some source -> (
                        match
                          ( get_string "type" source,
                            a2c_web_fetch_nonempty
                              (get_string "url" source),
                            a2c_web_fetch_nonempty
                              (get_string "file_id" source) )
                        with
                        | Some "url", Some url, _ ->
                            Some
                              ("[Document attached: " ^ url
                             ^ "]")
                        | Some "file", _, Some file_id ->
                            Some
                              ("[Document attached: file "
                             ^ file_id ^ "]")
                        | _ -> Some "[Document attached]")
                    | None -> Some "[Document attached]")
                | None -> None)
          in
          String.concat "\n"
            (List.filter_map
               (fun part -> part)
               [ Some (a2c_web_fetch_result_line content);
                 context; body ])
      | Some (Json.String text) -> text
      | Some other -> Json.to_string other
      | None -> "")

(* visible form for wires without an annotation spelling:
   retrieved_at joins the source line, and the document
   context/citations/source (base64 data verbatim) plus
   any unknown field are shown rather than dropped *)
let a2c_web_fetch_result_visible_text content =
  match a2c_web_fetch_result_error content with
  | Some error -> a2c_web_fetch_result_error_line error
  | None -> (
      match content with
      | Some (Json.Object _ as object_) ->
          let document = a2c_web_fetch_document content in
          let header =
            let line = a2c_web_fetch_result_line content in
            match
              a2c_web_fetch_nonempty
                (get_string "retrieved_at" object_)
            with
            | Some retrieved_at ->
                String.sub line 0 (String.length line - 1)
                ^ ", retrieved_at: " ^ retrieved_at ^ "]"
            | None -> line
          in
          let unknown known json =
            List.filter_map
              (fun (name, value) ->
                if List.mem name known then None
                else
                  Some (name ^ ": " ^ Json.to_string value))
              (fields_of json)
          in
          let document_lines =
            match document with
            | None -> []
            | Some document ->
                let context =
                  match get "context" document with
                  | Some (Json.String text) when text <> "" ->
                      [ text ]
                  | Some other ->
                      [ "context: " ^ Json.to_string other ]
                  | None -> []
                in
                let text =
                  match
                    a2c_web_fetch_document_text (Some document)
                  with
                  | Some text -> [ text ]
                  | None -> []
                in
                let citations =
                  match get "citations" document with
                  | Some citations ->
                      [ "citations: "
                        ^ Json.to_string citations ]
                  | None -> []
                in
                let source_lines =
                  match get "source" document with
                  | Some (Json.Object _ as source) -> (
                      let kind = get_string "type" source in
                      let media =
                        match
                          a2c_web_fetch_nonempty
                            (get_string "media_type" source)
                        with
                        | Some media ->
                            ", media_type: " ^ media
                        | None -> ""
                      in
                      match kind with
                      | Some "text" ->
                          [ "source: text" ^ media ]
                          @ unknown
                              [ "type"; "media_type"; "data" ]
                              source
                      | Some "base64" ->
                          [ "source: base64" ^ media
                            ^ (match get_string "data" source with
                               | Some data ->
                                   ", data: " ^ data
                               | None -> "") ]
                          @ unknown
                              [ "type"; "media_type"; "data" ]
                              source
                      | Some "url" ->
                          [ "source: url"
                            ^ (match get_string "url" source with
                               | Some url -> ", url: " ^ url
                               | None -> "") ]
                          @ unknown [ "type"; "url" ] source
                      | Some "file" ->
                          [ "source: file"
                            ^ (match
                                 get_string "file_id" source
                               with
                               | Some file_id ->
                                   ", file_id: " ^ file_id
                               | None -> "") ]
                          @ unknown [ "type"; "file_id" ] source
                      | _ ->
                          [ "source: " ^ Json.to_string source ])
                  | Some other ->
                      [ "source: " ^ Json.to_string other ]
                  | None -> []
                in
                context @ text @ citations @ source_lines
                @ unknown
                    ([ "type"; "title"; "context"; "citations";
                       "source" ]
                    @
                    if get_string "type" document = Some "text"
                    then [ "text" ]
                    else [])
                    document
          in
          let nested =
            match (document, get "content" object_) with
            | None, Some (Json.String text) -> [ text ]
            | None, Some other ->
                [ "content: " ^ Json.to_string other ]
            | _ -> []
          in
          String.concat "\n"
            ([ header ] @ document_lines @ nested
            @ unknown
                [ "type"; "url"; "retrieved_at"; "content" ]
                object_)
      | _ -> a2c_web_fetch_result_plain_text content)

(* code_execution_tool_result family: the three Anthropic
   block types and their content object shapes; content
   rides verbatim in canonical form *)
let a2c_code_execution_block_types =
  [ "code_execution_tool_result";
    "bash_code_execution_tool_result";
    "text_editor_code_execution_tool_result" ]

let a2c_code_execution_label block_type =
  match block_type with
  | "bash_code_execution_tool_result" -> "Bash code execution"
  | "text_editor_code_execution_tool_result" ->
      "Text editor code execution"
  | _ -> "Code execution"

(* label from a content object type alone (annotation
   read-out, where the block type is not carried) *)
let a2c_code_execution_content_label content_type =
  match content_type with
  | Some type_
    when String.length type_ >= 5
         && String.sub type_ 0 5 = "bash_" ->
      "Bash code execution"
  | Some type_
    when String.length type_ >= 12
         && String.sub type_ 0 12 = "text_editor_" ->
      "Text editor code execution"
  | _ -> "Code execution"

let a2c_code_execution_result_error content =
  match content with
  | Some (Json.Object _ as error) -> (
      match get_string "type" error with
      | Some
          ( "code_execution_tool_result_error"
          | "bash_code_execution_tool_result_error"
          | "text_editor_code_execution_tool_result_error" )
        ->
          Some error
      | Some _ -> None
      | None ->
          if get_string "error_code" error <> None then
            Some error
          else None)
  | _ -> None

(* the content object (result or error) as a canonical
   annotation, verbatim: encrypted_stdout, return_code,
   output file references and any unknown field survive
   wires that carry annotations *)
let a2c_code_execution_result_annotations content =
  match content with
  | Some (Json.Object _ as object_) -> [ object_ ]
  | _ -> []

let a2c_code_execution_nonempty = function
  | Some text when text <> "" -> Some text
  | _ -> None

let a2c_code_execution_error_line label error =
  let message =
    a2c_code_execution_nonempty
      (get_string "error_message" error)
  in
  let extra =
    List.exists
      (fun (name, _) ->
        name <> "type" && name <> "error_code"
        && name <> "error_message")
      (fields_of error)
  in
  (match get_string "error_code" error with
   | Some code when code <> "" ->
       "[" ^ label ^ " error: " ^ code
       ^ (match message with
          | Some message -> ": " ^ message
          | None -> "")
       ^ "]"
   | _ -> "[" ^ label ^ " error: " ^ Json.to_string error ^ "]")
  ^ if extra then " " ^ Json.to_string error else ""

(* output file references nested in a result content
   array ({type:code_execution_output, file_id} and the
   bash spelling); anything else reads out verbatim *)
let a2c_code_execution_output_lines object_ =
  match get "content" object_ with
  | Some (Json.Array items) ->
      List.map
        (fun item ->
          match
            ( get_string "type" item,
              a2c_code_execution_nonempty
                (get_string "file_id" item) )
          with
          | Some
              ( "code_execution_output"
              | "bash_code_execution_output" ),
            Some file_id ->
              "[Output file: " ^ file_id ^ "]"
          | _ -> Json.to_string item)
        items
  | Some (Json.String text) -> [ text ]
  | Some other -> [ "content: " ^ Json.to_string other ]
  | None -> []

(* result line + stdout/stderr/encrypted_stdout + output
   files only; the remaining fields ride the annotation
   separately (structured emits, result text). A
   text_editor view result reads out its file content, a
   create/str_replace result its flag/lines. A non-object
   content (tolerated shape) reads out verbatim rather
   than vanishing. *)
let a2c_code_execution_result_plain_text block_type content =
  let label = a2c_code_execution_label block_type in
  match a2c_code_execution_result_error content with
  | Some error -> a2c_code_execution_error_line label error
  | None -> (
      match content with
      | Some (Json.Object _ as object_) ->
          let header =
            match get "return_code" object_ with
            | Some (Json.Number code) ->
                "[" ^ label ^ " result: return_code " ^ code
                ^ "]"
            | Some other ->
                "[" ^ label ^ " result: return_code "
                ^ Json.to_string other ^ "]"
            | None -> "[" ^ label ^ " result]"
          in
          let stdout =
            a2c_code_execution_nonempty
              (get_string "stdout" object_)
          in
          let encrypted =
            match
              a2c_code_execution_nonempty
                (get_string "encrypted_stdout" object_)
            with
            | Some value ->
                Some ("encrypted_stdout: " ^ value)
            | None -> None
          in
          let stderr =
            match
              a2c_code_execution_nonempty
                (get_string "stderr" object_)
            with
            | Some value -> Some ("stderr: " ^ value)
            | None -> None
          in
          let editor =
            match get_string "type" object_ with
            | Some "text_editor_code_execution_view_result" ->
                List.filter_map
                  (fun part -> part)
                  [ (match
                       a2c_code_execution_nonempty
                         (get_string "file_type" object_)
                     with
                     | Some file_type ->
                         Some ("file_type: " ^ file_type)
                     | None -> None);
                    a2c_code_execution_nonempty
                      (get_string "content" object_) ]
            | Some "text_editor_code_execution_create_result" ->
                (match get "is_file_update" object_ with
                 | Some value ->
                     [ "is_file_update: "
                       ^ Json.to_string value ]
                 | None -> [])
            | Some
                "text_editor_code_execution_str_replace_result"
              ->
                List.filter_map
                  (fun name ->
                    match get name object_ with
                    | Some (Json.Array _) as value ->
                        Option.map
                          (fun value ->
                            name ^ ": " ^ Json.to_string value)
                          value
                    | _ -> None)
                  [ "lines"; "new_lines"; "old_lines" ]
            | _ -> []
          in
          String.concat "\n"
            ([ header ]
            @ List.filter_map
                (fun part -> part)
                [ stdout; encrypted; stderr ]
            @ editor
            @
            if editor = [] then
              a2c_code_execution_output_lines object_
            else [])
      | Some (Json.String text) -> text
      | Some other -> Json.to_string other
      | None -> "")

(* visible form for wires without an annotation spelling:
   every field the plain form leaves to the annotation
   (view line counts, str_replace ranges, unknown fields)
   is shown rather than dropped *)
let a2c_code_execution_result_visible_text block_type content
    =
  match a2c_code_execution_result_error content with
  | Some error ->
      a2c_code_execution_error_line
        (a2c_code_execution_label block_type)
        error
  | None -> (
      match content with
      | Some (Json.Object _ as object_) ->
          let known =
            [ "type"; "stdout"; "encrypted_stdout"; "stderr";
              "return_code"; "content"; "file_type";
              "is_file_update"; "lines"; "new_lines";
              "old_lines" ]
          in
          let extras =
            List.filter_map
              (fun (name, value) ->
                if List.mem name known then None
                else
                  Some (name ^ ": " ^ Json.to_string value))
              (fields_of object_)
          in
          String.concat "\n"
            (a2c_code_execution_result_plain_text block_type
               content
            :: extras)
      | _ ->
          a2c_code_execution_result_plain_text block_type
            content)

(* tool_search_tool_result content shapes: one
   tool_search_tool_search_result object {tool_references:
   [{type:tool_reference, tool_name}]}, or one
   tool_search_tool_result_error object; both ride
   verbatim in canonical form *)
let a2c_tool_search_result_error content =
  match content with
  | Some (Json.Object _ as error) -> (
      match get_string "type" error with
      | Some "tool_search_tool_result_error" -> Some error
      | Some _ -> None
      | None ->
          if get_string "error_code" error <> None then
            Some error
          else None)
  | _ -> None

(* the content object (result or error) as a canonical
   annotation, verbatim: every tool_reference and any
   unknown field survive wires that carry annotations *)
let a2c_tool_search_result_annotations content =
  match content with
  | Some (Json.Object _ as object_) -> [ object_ ]
  | _ -> []

let a2c_tool_search_nonempty = function
  | Some text when text <> "" -> Some text
  | _ -> None

let a2c_tool_search_error_line error =
  let message =
    a2c_tool_search_nonempty
      (get_string "error_message" error)
  in
  let extra =
    List.exists
      (fun (name, _) ->
        name <> "type" && name <> "error_code"
        && name <> "error_message")
      (fields_of error)
  in
  (match get_string "error_code" error with
   | Some code when code <> "" ->
       "[Tool search error: " ^ code
       ^ (match message with
          | Some message -> ": " ^ message
          | None -> "")
       ^ "]"
   | _ -> "[Tool search error: " ^ Json.to_string error ^ "]")
  ^ if extra then " " ^ Json.to_string error else ""

(* tool names named by the tool_references array, in
   order; a bare string reference reads as its name *)
let a2c_tool_search_tool_names content =
  match content with
  | Some object_ -> (
      match get "tool_references" object_ with
      | Some (Json.Array items) ->
          List.filter_map
            (fun item ->
              match item with
              | Json.String name when name <> "" -> Some name
              | _ ->
                  a2c_tool_search_nonempty
                    (get_string "tool_name" item))
            items
      | _ -> [])
  | None -> []

(* tool-name line only; the tool_reference objects ride
   the annotation separately (structured emits, result
   text). A non-object content (tolerated shape) reads
   out verbatim rather than vanishing. *)
let a2c_tool_search_result_plain_text content =
  match a2c_tool_search_result_error content with
  | Some error -> a2c_tool_search_error_line error
  | None -> (
      match content with
      | Some (Json.Object _) -> (
          match a2c_tool_search_tool_names content with
          | [] -> "[Tool search result]"
          | names ->
              "[Tool search result: "
              ^ String.concat ", " names ^ "]")
      | Some (Json.String text) -> text
      | Some other -> Json.to_string other
      | None -> "")

(* visible form for wires without an annotation spelling:
   tool references that are not a plain tool_reference
   (unknown fields, other shapes) and any unknown content
   field are shown rather than dropped *)
let a2c_tool_search_result_visible_text content =
  match a2c_tool_search_result_error content with
  | Some error -> a2c_tool_search_error_line error
  | None -> (
      match content with
      | Some (Json.Object _ as object_) ->
          let reference_lines =
            match get "tool_references" object_ with
            | Some (Json.Array items) ->
                List.filter_map
                  (fun item ->
                    match item with
                    | Json.Object _ ->
                        let extra =
                          List.exists
                            (fun (name, _) ->
                              name <> "type"
                              && name <> "tool_name")
                            (fields_of item)
                        in
                        if
                          get_string "type" item
                          = Some "tool_reference"
                          && not extra
                        then None
                        else Some (Json.to_string item)
                    | Json.String _ -> None
                    | other -> Some (Json.to_string other))
                  items
            | Some other ->
                [ "tool_references: " ^ Json.to_string other ]
            | None -> []
          in
          let extras =
            List.filter_map
              (fun (name, value) ->
                if
                  List.mem name [ "type"; "tool_references" ]
                then None
                else
                  Some (name ^ ": " ^ Json.to_string value))
              (fields_of object_)
          in
          String.concat "\n"
            (a2c_tool_search_result_plain_text content
             :: (reference_lines @ extras))
      | _ -> a2c_tool_search_result_plain_text content)

(* server_tool_use helpers over the verbatim canonical
   id/name/input *)

(* plain line for structured wires; id rides the
   annotation, name and the verbatim input stay visible *)
let a2c_server_tool_use_plain_text id name input =
  let name = Option.value name ~default:"" in
  let input =
    match input with
    | Some input -> Json.to_string input
    | None -> ""
  in
  match (name, input, id) with
  | "", "", Some id -> "[Server tool use: " ^ id ^ "]"
  | "", "", None -> "[Server tool use]"
  | "", input, _ -> "[Server tool use: " ^ input ^ "]"
  | name, "", _ -> "[Server tool use: " ^ name ^ "]"
  | name, input, _ ->
      "[Server tool use: " ^ name ^ " " ^ input ^ "]"

(* visible form for wires without an annotation spelling:
   the id is shown too, so nothing is dropped *)
let a2c_server_tool_use_visible_text id name input =
  match (name, id) with
  | Some name, Some id when name <> "" && id <> "" ->
      let input =
        match input with
        | Some input -> " " ^ Json.to_string input
        | None -> ""
      in
      "[Server tool use: " ^ name ^ " (" ^ id ^ ")" ^ input
      ^ "]"
  | _ -> a2c_server_tool_use_plain_text id name input

(* the block verbatim as a canonical annotation:
   id/name/input untouched, nested input included *)
let a2c_server_tool_use_annotation id name input =
  Json.Object
    ([ ("type", Json.String "server_tool_use") ]
    @ (match id with
       | Some id -> [ ("id", Json.String id) ]
       | None -> [])
    @ (match name with
       | Some name -> [ ("name", Json.String name) ]
       | None -> [])
    @
    match input with
    | Some input -> [ ("input", input) ]
    | None -> [])

(* Anthropic wire server_tool_use block: id/name/input
   restore verbatim *)
let a2c_anthropic_server_tool_use_block id name cache input =
  match a2c_server_tool_use_annotation id name input with
  | Json.Object fields ->
      Json.Object
        (fields
        @
        match cache with
        | Some cache -> [ ("cache_control", cache) ]
        | None -> [])
  | other -> other

(* parse an Anthropic server_tool_use block (also nested
   in tool_result content, and tolerated on
   Chat/Responses parts/items): id/name/input verbatim *)
let a2c_server_tool_use_of_json item cache =
  let id = get_string "id" item in
  let name = get_string "name" item in
  let input = get "input" item in
  if id = None && name = None && input = None then None
  else Some (A2c_server_tool_use (id, name, cache, input))

(* every annotation/citation on a content-part array,
   verbatim, in part order (result parse); search_result
   blocks nest their citations on the inner text blocks
   (and tool_result nests whole blocks), so recurse into
   those content arrays instead of dropping them;
   web_search_tool_result contributes its result objects
   (or error object) verbatim, web_fetch_tool_result, the
   code_execution_tool_result family and
   tool_search_tool_result their content object
   verbatim, server_tool_use the whole block verbatim
   (id/name/input) *)
let rec a2c_annotations_of_item item =
  a2c_annotations_of item
  @
  match get_string "type" item with
  | Some ("search_result" | "tool_result") -> (
      match get "content" item with
      | Some (Json.Array items) ->
          List.concat_map a2c_annotations_of_item items
      | _ -> [])
  | Some "web_search_tool_result" ->
      a2c_web_search_result_annotations (get "content" item)
  | Some "web_fetch_tool_result" ->
      a2c_web_fetch_result_annotations (get "content" item)
  | Some
      ( "code_execution_tool_result"
      | "bash_code_execution_tool_result"
      | "text_editor_code_execution_tool_result" ) ->
      a2c_code_execution_result_annotations
        (get "content" item)
  | Some "tool_search_tool_result" ->
      a2c_tool_search_result_annotations
        (get "content" item)
  | Some "server_tool_use" -> [ item ]
  | _ -> []

let a2c_annotations_of_parts = function
  | Some (Json.Array items) ->
      List.concat_map a2c_annotations_of_item items
  | _ -> []

(* visible citation line for wires without an annotation
   spelling; an annotation with no title/url/file field
   rides as its compact JSON rather than vanishing.
   Anthropic native citations read out through
   document_title (char/page/content-block locations) or
   title+url (web search results), Gemini citation
   sources through title+uri; a bare cited_text rides as
   a short excerpt instead of the whole JSON, and a
   source with no title/uri at all (indices, license, or
   publicationDate only) rides as its compact JSON so
   those fields are not lost either. *)
let a2c_annotation_citation_base annotation =
  let nonempty = function
    | Some text when text <> "" -> Some text
    | _ -> None
  in
  let first_field names =
    List.find_map
      (fun name -> nonempty (get_string name annotation))
      names
  in
  let title =
    first_field
      [ "title"; "filename"; "name"; "document_title" ]
  in
  let url =
    match nonempty (get_string "url" annotation) with
    | Some _ as value -> value
    | None -> nonempty (get_string "uri" annotation)
  in
  let file_id = nonempty (get_string "file_id" annotation) in
  match (title, url, file_id) with
  | Some title, Some url, _ ->
      "[Source: " ^ title ^ " (" ^ url ^ ")]"
  | Some title, None, Some file_id ->
      "[Source: " ^ title ^ " (file " ^ file_id ^ ")]"
  | Some title, None, None -> "[Source: " ^ title ^ "]"
  | None, Some url, _ -> "[Source: " ^ url ^ "]"
  | None, None, Some file_id -> "[Source: file " ^ file_id ^ "]"
  | None, None, None -> (
      match nonempty (get_string "cited_text" annotation) with
      | Some cited ->
          let excerpt =
            let limit = 80 in
            if String.length cited <= limit then cited
            else begin
              (* back off to a UTF-8 boundary *)
              let cut = ref limit in
              while
                !cut > 0
                && Char.code cited.[!cut] land 0xC0 = 0x80
              do
                decr cut
              done;
              String.sub cited 0 !cut ^ "..."
            end
          in
          "[Source: \"" ^ excerpt ^ "\"]"
      | None ->
          "[Source: " ^ Json.to_string annotation ^ "]")

(* a web_search_result annotation also carries page_age /
   encrypted_content, which have no visible-citation
   spelling; append them rather than dropping silently.
   A web_fetch_result annotation reads out in full visible
   form (retrieved_at, document context/text/source), an
   error annotation as its error line; a code execution
   result/error annotation likewise reads out in full
   visible form (stdout/stderr/return_code/output files),
   labelled from its content type; a tool search
   result/error annotation reads out its tool names /
   error line *)
let a2c_annotation_citation annotation =
  match get_string "type" annotation with
  | Some "web_fetch_result" ->
      a2c_web_fetch_result_visible_text (Some annotation)
  | Some "web_fetch_tool_result_error" ->
      a2c_web_fetch_result_error_line annotation
  | Some "web_fetch_tool_result" ->
      a2c_web_fetch_result_visible_text
        (get "content" annotation)
  | Some
      ( "code_execution_result"
      | "encrypted_code_execution_result"
      | "bash_code_execution_result"
      | "encrypted_bash_code_execution_result"
      | "text_editor_code_execution_view_result"
      | "text_editor_code_execution_create_result"
      | "text_editor_code_execution_str_replace_result" ) ->
      a2c_code_execution_result_visible_text
        (match get_string "type" annotation with
         | Some type_
           when String.length type_ >= 5
                && String.sub type_ 0 5 = "bash_"
                || String.length type_ >= 15
                   && String.sub type_ 0 15
                      = "encrypted_bash_" ->
             "bash_code_execution_tool_result"
         | Some type_
           when String.length type_ >= 12
                && String.sub type_ 0 12 = "text_editor_" ->
             "text_editor_code_execution_tool_result"
         | _ -> "code_execution_tool_result")
        (Some annotation)
  | Some
      ( "code_execution_tool_result_error"
      | "bash_code_execution_tool_result_error"
      | "text_editor_code_execution_tool_result_error" ) ->
      a2c_code_execution_error_line
        (a2c_code_execution_content_label
           (get_string "type" annotation))
        annotation
  | Some
      ( ("code_execution_tool_result"
        | "bash_code_execution_tool_result"
        | "text_editor_code_execution_tool_result") as
        block_type ) ->
      a2c_code_execution_result_visible_text block_type
        (get "content" annotation)
  | Some "tool_search_tool_search_result" ->
      a2c_tool_search_result_visible_text (Some annotation)
  | Some "tool_search_tool_result_error" ->
      a2c_tool_search_error_line annotation
  | Some "tool_search_tool_result" ->
      a2c_tool_search_result_visible_text
        (get "content" annotation)
  | Some "tool_reference" -> (
      match
        a2c_tool_search_nonempty
          (get_string "tool_name" annotation)
      with
      | Some name ->
          let extra =
            List.exists
              (fun (name, _) ->
                name <> "type" && name <> "tool_name")
              (fields_of annotation)
          in
          "[Tool reference: " ^ name ^ "]"
          ^ if extra then " " ^ Json.to_string annotation
            else ""
      | None ->
          "[Tool reference: " ^ Json.to_string annotation
          ^ "]")
  | Some "server_tool_use" ->
      a2c_server_tool_use_visible_text
        (get_string "id" annotation)
        (get_string "name" annotation)
        (get "input" annotation)
  | _ ->
      let base = a2c_annotation_citation_base annotation in
      let extras =
        List.filter_map
          (fun name ->
            match get name annotation with
            | Some (Json.String value) when value <> "" ->
                Some (name ^ ": " ^ value)
            | Some (Json.Number value) ->
                Some (name ^ ": " ^ value)
            | _ -> None)
          [ "page_age"; "encrypted_content" ]
      in
      match extras with
      | [] -> base
      | _ ->
          let stem =
            if
              String.length base > 0
              && base.[String.length base - 1] = ']'
            then String.sub base 0 (String.length base - 1)
            else base
          in
          stem ^ ", " ^ String.concat ", " extras ^ "]"

let a2c_text_with_citations text annotations =
  match annotations with
  | [] -> text
  | _ ->
      let citations =
        String.concat "\n"
          (List.map a2c_annotation_citation annotations)
      in
      if text = "" then citations else text ^ "\n" ^ citations

(* Chat wire text part; the annotations key appears only
   when annotations are present, so an unannotated part is
   byte-identical to before *)
let a2c_chat_text_block text cache annotations =
  Json.Object
    ([ ("type", Json.String "text"); ("text", Json.String text) ]
    @ (match annotations with
       | [] -> []
       | _ -> [ ("annotations", Json.Array annotations) ])
    @
    match cache with
    | Some cache -> [ ("cache_control", cache) ]
    | None -> [])

(* Anthropic wire text block: native-shaped annotations
   restore verbatim into the citations array, the rest
   degrade to visible citation lines in the text; the
   citations key appears only when native citations are
   present, so an unannotated block is byte-identical to
   before *)
let a2c_anthropic_text_block text annotations =
  let native, other = a2c_partition_citations annotations in
  Json.Object
    ([ ( "type", Json.String "text" );
       ( "text",
         Json.String (a2c_text_with_citations text other) ) ]
    @
    match native with
    | [] -> []
    | _ -> [ ("citations", Json.Array native) ])

(* search_result helpers over the canonical nested shape *)
let a2c_search_result_citations nested =
  List.concat_map snd nested

(* visible source line for the block itself, in the same
   spelling as a visible citation; None when the block
   carries neither title nor source *)
let a2c_search_result_header source title =
  let fields =
    (match title with
     | Some title when title <> "" ->
         [ ("title", Json.String title) ]
     | _ -> [])
    @
    match source with
    | Some source when source <> "" ->
        [ ("url", Json.String source) ]
    | _ -> []
  in
  match fields with
  | [] -> None
  | _ -> Some (a2c_annotation_citation (Json.Object fields))

(* header + nested texts, citations left to the caller's
   annotation spelling (structured emits, result text) *)
let a2c_search_result_plain_text source title nested =
  String.concat "\n"
    (List.filter
       (fun text -> text <> "")
       ((match a2c_search_result_header source title with
         | Some header -> [ header ]
         | None -> [])
       @ List.map fst nested))

(* header + nested texts with the citations the caller
   wants shown read out as visible lines (plain-text and
   Gemini wires); [show] picks which nested citations
   stay visible, e.g. Gemini restores its own shape as
   citationMetadata and only shows the rest *)
let a2c_search_result_visible_text show source title nested =
  String.concat "\n"
    (List.filter
       (fun text -> text <> "")
       ((match a2c_search_result_header source title with
         | Some header -> [ header ]
         | None -> [])
       @ List.map
           (fun (text, citations) ->
             a2c_text_with_citations text (show citations))
           nested))

(* Anthropic wire search_result block: source/title and
   the nested text blocks restore natively, nested
   citations verbatim in each text block citations array
   (the key appears only when citations are present) *)
let a2c_anthropic_search_result_block source title cache
    nested =
  Json.Object
    ([ ("type", Json.String "search_result") ]
    @ (match source with
       | Some source -> [ ("source", Json.String source) ]
       | None -> [])
    @ (match title with
       | Some title -> [ ("title", Json.String title) ]
       | None -> [])
    @ [ ( "content",
          Json.Array
            (List.map
               (fun (text, citations) ->
                 Json.Object
                   ([ ("type", Json.String "text");
                      ("text", Json.String text) ]
                   @
                   match citations with
                   | [] -> []
                   | _ ->
                       [ ("citations", Json.Array citations) ]))
               nested) ) ]
    @
    match cache with
    | Some cache -> [ ("cache_control", cache) ]
    | None -> [])

(* (text, annotations) parts a structured wire carries a
   search_result as: the source header first, then each
   nested text block with its own citations, so the
   per-block citation association survives the flatten *)
let a2c_search_result_text_parts source title nested =
  (match a2c_search_result_header source title with
   | Some header -> [ (header, []) ]
   | None -> [])
  @ nested

(* Responses wire blocks for a canonical search_result,
   mirroring the A2c_text annotations rule: output_text
   always carries the key, input_text only when present *)
let a2c_search_result_responses_blocks text_type source title
    nested =
  let parts = a2c_search_result_text_parts source title nested in
  let parts = if parts = [] then [ ("", []) ] else parts in
  List.map
    (fun (text, annotations) ->
      Json.Object
        ([ ("type", Json.String text_type);
           ("text", Json.String text) ]
        @
        if text_type = "output_text" || annotations <> [] then
          [ ("annotations", Json.Array annotations) ]
        else []))
    parts

(* parse an Anthropic search_result block (also nested in
   tool_result content, and tolerated on Chat/Responses
   parts): source/title verbatim, nested text blocks with
   their citations in canonical annotation shape. A
   citations array on the block itself (non-spec) rides
   an extra empty nested block rather than vanishing. *)
let a2c_search_result_of_json item cache =
  let source =
    match get_string "source" item with
    | Some _ as value -> value
    | None -> (
        match get "source" item with
        | Some source -> get_string "url" source
        | None -> None)
  in
  let title = get_string "title" item in
  let nested =
    match get "content" item with
    | Some (Json.String text) -> [ (text, []) ]
    | Some (Json.Array items) ->
        List.filter_map
          (fun block ->
            match block with
            | Json.String text -> Some (text, [])
            | Json.Object _ ->
                let text =
                  match get_string "text" block with
                  | Some _ as value -> value
                  | None -> (
                      match get_string "output_text" block with
                      | Some _ as value -> value
                      | None -> get_string "input_text" block)
                in
                let citations = a2c_annotations_of block in
                (match text with
                 | Some text -> Some (text, citations)
                 | None ->
                     if citations = [] then None
                     else Some ("", citations))
            | _ -> None)
          items
    | _ -> []
  in
  let nested =
    match a2c_annotations_of item with
    | [] -> nested
    | citations -> nested @ [ ("", citations) ]
  in
  if source = None && title = None && nested = [] then None
  else Some (A2c_search_result (source, title, cache, nested))

(* wires without a search_result spelling (Chat /
   Responses) carry it expanded: source header plus each
   nested text block as its own A2c_text with its
   citations as annotations, cache_control on the last *)
let a2c_expand_search_results messages =
  List.map
    (fun message ->
      { message with
        a2c_parts =
          List.concat_map
            (function
              | A2c_search_result (source, title, cache, nested) ->
                  let parts =
                    a2c_search_result_text_parts source title
                      nested
                  in
                  let parts =
                    if parts = [] then [ ("", []) ] else parts
                  in
                  let last = List.length parts - 1 in
                  List.mapi
                    (fun index (text, annotations) ->
                      A2c_text
                        ( text,
                          (if index = last then cache else None),
                          annotations ))
                    parts
              | part -> [ part ])
            message.a2c_parts })
    messages

(* web_search_tool_result helpers over the verbatim
   canonical content *)

(* plain source line for one result: title/url only, the
   remaining fields ride the annotation; a result with
   neither reads out as its full object instead *)
let a2c_web_search_result_line item =
  let fields =
    (match get_string "title" item with
     | Some title when title <> "" ->
         [ ("title", Json.String title) ]
     | _ -> [])
    @
    match get_string "url" item with
    | Some url when url <> "" -> [ ("url", Json.String url) ]
    | _ -> []
  in
  match fields with
  | [] -> a2c_annotation_citation item
  | _ -> a2c_annotation_citation (Json.Object fields)

let a2c_web_search_result_error_line error =
  match get_string "error_code" error with
  | Some code when code <> "" ->
      let extra =
        List.exists
          (fun (name, _) ->
            name <> "type" && name <> "error_code")
          (fields_of error)
      in
      "[Web search error: " ^ code ^ "]"
      ^ if extra then " " ^ Json.to_string error else ""
  | _ -> "[Web search error: " ^ Json.to_string error ^ "]"

(* source/error lines only; per-result fields ride
   annotations separately (structured emits, result text).
   A non-list, non-error content (tolerated shape) reads
   out verbatim rather than vanishing. *)
let a2c_web_search_result_plain_text content =
  match a2c_web_search_result_error content with
  | Some error -> a2c_web_search_result_error_line error
  | None -> (
      match content with
      | Some (Json.Array items) ->
          String.concat "\n"
            (List.map a2c_web_search_result_line items)
      | Some (Json.String text) -> text
      | Some other -> Json.to_string other
      | None -> "")

(* visible form for wires without an annotation spelling:
   each result line also shows page_age/encrypted_content *)
let a2c_web_search_result_visible_text content =
  match a2c_web_search_result_error content with
  | Some error -> a2c_web_search_result_error_line error
  | None -> (
      match content with
      | Some (Json.Array items) ->
          String.concat "\n"
            (List.map a2c_annotation_citation items)
      | _ -> a2c_web_search_result_plain_text content)

(* Anthropic wire web_search_tool_result block: tool_use_id
   and content restore verbatim (list or error object) *)
let a2c_anthropic_web_search_result_block tool_use_id cache
    content =
  Json.Object
    ([ ("type", Json.String "web_search_tool_result") ]
    @ (match tool_use_id with
       | Some id -> [ ("tool_use_id", Json.String id) ]
       | None -> [])
    @ (match content with
       | Some content -> [ ("content", content) ]
       | None -> [])
    @
    match cache with
    | Some cache -> [ ("cache_control", cache) ]
    | None -> [])

(* (text, annotations) parts a structured wire carries a
   web_search_tool_result as: one source line per result
   with that result object verbatim as its annotation, so
   the per-result association survives the flatten *)
let a2c_web_search_result_text_parts content =
  match a2c_web_search_result_error content with
  | Some error ->
      [ (a2c_web_search_result_error_line error, [ error ]) ]
  | None -> (
      match content with
      | Some (Json.Array items) ->
          List.map
            (fun item ->
              (a2c_web_search_result_line item, [ item ]))
            items
      | Some _ ->
          [ (a2c_web_search_result_plain_text content, []) ]
      | None -> [])

(* Responses wire blocks for a canonical
   web_search_tool_result, mirroring the search_result
   annotations rule *)
let a2c_web_search_result_responses_blocks text_type content =
  let parts = a2c_web_search_result_text_parts content in
  let parts = if parts = [] then [ ("", []) ] else parts in
  List.map
    (fun (text, annotations) ->
      Json.Object
        ([ ("type", Json.String text_type);
           ("text", Json.String text) ]
        @
        if text_type = "output_text" || annotations <> [] then
          [ ("annotations", Json.Array annotations) ]
        else []))
    parts

(* parse an Anthropic web_search_tool_result block (also
   nested in tool_result content, and tolerated on
   Chat/Responses parts): tool_use_id and content verbatim,
   encrypted_content/page_age/error_code untouched *)
let a2c_web_search_result_of_json item cache =
  let tool_use_id = get_string "tool_use_id" item in
  let content = get "content" item in
  if tool_use_id = None && content = None then None
  else Some (A2c_web_search_result (tool_use_id, cache, content))

(* wires without a web_search_tool_result spelling (Chat /
   Responses) carry it expanded: one source-line A2c_text
   per result with the result object as its annotation,
   cache_control on the last *)
let a2c_expand_web_search_results messages =
  List.map
    (fun message ->
      { message with
        a2c_parts =
          List.concat_map
            (function
              | A2c_web_search_result (_, cache, content) ->
                  let parts =
                    a2c_web_search_result_text_parts content
                  in
                  let parts =
                    if parts = [] then [ ("", []) ] else parts
                  in
                  let last = List.length parts - 1 in
                  List.mapi
                    (fun index (text, annotations) ->
                      A2c_text
                        ( text,
                          (if index = last then cache else None),
                          annotations ))
                    parts
              | part -> [ part ])
            message.a2c_parts })
    messages

(* Anthropic wire web_fetch_tool_result block: tool_use_id
   and content restore verbatim (result or error object) *)
let a2c_anthropic_web_fetch_result_block tool_use_id cache
    content =
  Json.Object
    ([ ("type", Json.String "web_fetch_tool_result") ]
    @ (match tool_use_id with
       | Some id -> [ ("tool_use_id", Json.String id) ]
       | None -> [])
    @ (match content with
       | Some content -> [ ("content", content) ]
       | None -> [])
    @
    match cache with
    | Some cache -> [ ("cache_control", cache) ]
    | None -> [])

(* (text, annotations) part a structured wire carries a
   web_fetch_tool_result as: source line + fetched text
   with the content object verbatim as its annotation *)
let a2c_web_fetch_result_text_parts content =
  match a2c_web_fetch_result_error content with
  | Some error ->
      [ (a2c_web_fetch_result_error_line error, [ error ]) ]
  | None -> (
      match content with
      | Some (Json.Object _ as object_) ->
          [ ( a2c_web_fetch_result_plain_text content,
              [ object_ ] ) ]
      | Some _ ->
          [ (a2c_web_fetch_result_plain_text content, []) ]
      | None -> [])

(* Responses wire blocks for a canonical
   web_fetch_tool_result, mirroring the
   web_search_tool_result annotations rule *)
let a2c_web_fetch_result_responses_blocks text_type content =
  let parts = a2c_web_fetch_result_text_parts content in
  let parts = if parts = [] then [ ("", []) ] else parts in
  List.map
    (fun (text, annotations) ->
      Json.Object
        ([ ("type", Json.String text_type);
           ("text", Json.String text) ]
        @
        if text_type = "output_text" || annotations <> [] then
          [ ("annotations", Json.Array annotations) ]
        else []))
    parts

(* parse an Anthropic web_fetch_tool_result block (also
   nested in tool_result content, and tolerated on
   Chat/Responses parts/items): tool_use_id and content
   verbatim, retrieved_at/document/error_code untouched *)
let a2c_web_fetch_result_of_json item cache =
  let tool_use_id = get_string "tool_use_id" item in
  let content = get "content" item in
  if tool_use_id = None && content = None then None
  else Some (A2c_web_fetch_result (tool_use_id, cache, content))

(* wires without a web_fetch_tool_result spelling (Chat /
   Responses) carry it expanded: one source-line +
   fetched-text A2c_text with the content object as its
   annotation, cache_control on the text part *)
let a2c_expand_web_fetch_results messages =
  List.map
    (fun message ->
      { message with
        a2c_parts =
          List.concat_map
            (function
              | A2c_web_fetch_result (_, cache, content) ->
                  let parts =
                    a2c_web_fetch_result_text_parts content
                  in
                  let parts =
                    if parts = [] then [ ("", []) ] else parts
                  in
                  let last = List.length parts - 1 in
                  List.mapi
                    (fun index (text, annotations) ->
                      A2c_text
                        ( text,
                          (if index = last then cache else None),
                          annotations ))
                    parts
              | part -> [ part ])
            message.a2c_parts })
    messages

(* Anthropic wire code_execution_tool_result family block:
   block type, tool_use_id and content restore verbatim
   (result or error object) *)
let a2c_anthropic_code_execution_result_block block_type
    tool_use_id cache content =
  Json.Object
    ([ ("type", Json.String block_type) ]
    @ (match tool_use_id with
       | Some id -> [ ("tool_use_id", Json.String id) ]
       | None -> [])
    @ (match content with
       | Some content -> [ ("content", content) ]
       | None -> [])
    @
    match cache with
    | Some cache -> [ ("cache_control", cache) ]
    | None -> [])

(* (text, annotations) part a structured wire carries a
   code_execution_tool_result as: result line +
   stdout/stderr with the content object verbatim as its
   annotation *)
let a2c_code_execution_result_text_parts block_type content =
  match a2c_code_execution_result_error content with
  | Some error ->
      [ ( a2c_code_execution_error_line
            (a2c_code_execution_label block_type)
            error,
          [ error ] ) ]
  | None -> (
      match content with
      | Some (Json.Object _ as object_) ->
          [ ( a2c_code_execution_result_plain_text block_type
                content,
              [ object_ ] ) ]
      | Some _ ->
          [ ( a2c_code_execution_result_plain_text block_type
                content,
              [] ) ]
      | None -> [])

(* Responses wire blocks for a canonical
   code_execution_tool_result, mirroring the
   web_fetch_tool_result annotations rule *)
let a2c_code_execution_result_responses_blocks text_type
    block_type content =
  let parts =
    a2c_code_execution_result_text_parts block_type content
  in
  let parts = if parts = [] then [ ("", []) ] else parts in
  List.map
    (fun (text, annotations) ->
      Json.Object
        ([ ("type", Json.String text_type);
           ("text", Json.String text) ]
        @
        if text_type = "output_text" || annotations <> [] then
          [ ("annotations", Json.Array annotations) ]
        else []))
    parts

(* parse an Anthropic code_execution_tool_result family
   block (also nested in tool_result content, and
   tolerated on Chat/Responses parts/items): block type,
   tool_use_id and content verbatim,
   stdout/stderr/return_code/error_code untouched *)
let a2c_code_execution_result_of_json block_type item cache =
  let tool_use_id = get_string "tool_use_id" item in
  let content = get "content" item in
  if tool_use_id = None && content = None then None
  else
    Some
      (A2c_code_execution_result
         (block_type, tool_use_id, cache, content))

(* wires without a code_execution_tool_result spelling
   (Chat / Responses) carry it expanded: one result-line +
   stdout/stderr A2c_text with the content object as its
   annotation, cache_control on the text part *)
let a2c_expand_code_execution_results messages =
  List.map
    (fun message ->
      { message with
        a2c_parts =
          List.concat_map
            (function
              | A2c_code_execution_result
                  (block_type, _, cache, content) ->
                  let parts =
                    a2c_code_execution_result_text_parts
                      block_type content
                  in
                  let parts =
                    if parts = [] then [ ("", []) ] else parts
                  in
                  let last = List.length parts - 1 in
                  List.mapi
                    (fun index (text, annotations) ->
                      A2c_text
                        ( text,
                          (if index = last then cache else None),
                          annotations ))
                    parts
              | part -> [ part ])
            message.a2c_parts })
    messages

(* Anthropic wire tool_search_tool_result block:
   tool_use_id and content restore verbatim (result or
   error object) *)
let a2c_anthropic_tool_search_result_block tool_use_id cache
    content =
  Json.Object
    ([ ("type", Json.String "tool_search_tool_result") ]
    @ (match tool_use_id with
       | Some id -> [ ("tool_use_id", Json.String id) ]
       | None -> [])
    @ (match content with
       | Some content -> [ ("content", content) ]
       | None -> [])
    @
    match cache with
    | Some cache -> [ ("cache_control", cache) ]
    | None -> [])

(* (text, annotations) part a structured wire carries a
   tool_search_tool_result as: tool-name line with the
   content object verbatim as its annotation *)
let a2c_tool_search_result_text_parts content =
  match a2c_tool_search_result_error content with
  | Some error ->
      [ (a2c_tool_search_error_line error, [ error ]) ]
  | None -> (
      match content with
      | Some (Json.Object _ as object_) ->
          [ ( a2c_tool_search_result_plain_text content,
              [ object_ ] ) ]
      | Some _ ->
          [ (a2c_tool_search_result_plain_text content, []) ]
      | None -> [])

(* Responses wire blocks for a canonical
   tool_search_tool_result, mirroring the
   web_fetch_tool_result annotations rule *)
let a2c_tool_search_result_responses_blocks text_type content =
  let parts = a2c_tool_search_result_text_parts content in
  let parts = if parts = [] then [ ("", []) ] else parts in
  List.map
    (fun (text, annotations) ->
      Json.Object
        ([ ("type", Json.String text_type);
           ("text", Json.String text) ]
        @
        if text_type = "output_text" || annotations <> [] then
          [ ("annotations", Json.Array annotations) ]
        else []))
    parts

(* parse an Anthropic tool_search_tool_result block (also
   nested in tool_result content, and tolerated on
   Chat/Responses parts/items): tool_use_id and content
   verbatim, tool_references/error_code untouched *)
let a2c_tool_search_result_of_json item cache =
  let tool_use_id = get_string "tool_use_id" item in
  let content = get "content" item in
  if tool_use_id = None && content = None then None
  else Some (A2c_tool_search_result (tool_use_id, cache, content))

(* wires without a tool_search_tool_result spelling (Chat /
   Responses) carry it expanded: one tool-name-line
   A2c_text with the content object as its annotation,
   cache_control on the text part *)
let a2c_expand_tool_search_results messages =
  List.map
    (fun message ->
      { message with
        a2c_parts =
          List.concat_map
            (function
              | A2c_tool_search_result (_, cache, content) ->
                  let parts =
                    a2c_tool_search_result_text_parts content
                  in
                  let parts =
                    if parts = [] then [ ("", []) ] else parts
                  in
                  let last = List.length parts - 1 in
                  List.mapi
                    (fun index (text, annotations) ->
                      A2c_text
                        ( text,
                          (if index = last then cache else None),
                          annotations ))
                    parts
              | part -> [ part ])
            message.a2c_parts })
    messages

(* wires without a server_tool_use spelling (Chat /
   Responses) carry it expanded: one visible A2c_text
   with the whole block verbatim as its annotation,
   cache_control on the text part *)
let a2c_expand_server_tool_uses messages =
  List.map
    (fun message ->
      { message with
        a2c_parts =
          List.map
            (function
              | A2c_server_tool_use (id, name, cache, input) ->
                  A2c_text
                    ( a2c_server_tool_use_plain_text id name
                        input,
                      cache,
                      [ a2c_server_tool_use_annotation id name
                          input ] )
              | part -> part)
            message.a2c_parts })
    messages

(* Responses wire block for a canonical server_tool_use,
   mirroring the web_search_tool_result annotations rule *)
let a2c_server_tool_use_responses_blocks text_type id name
    input =
  [ Json.Object
      ([ ("type", Json.String text_type);
         ( "text",
           Json.String
             (a2c_server_tool_use_plain_text id name input) ) ]
      @ [ ( "annotations",
            Json.Array
              [ a2c_server_tool_use_annotation id name input ]
          ) ]) ]

let a2c_content_text parts =
  String.concat "\n"
    (List.map
       (function
         | A2c_text (text, _, annotations) ->
             a2c_text_with_citations text annotations
         | A2c_refusal (text, _) -> text
         | A2c_image _ -> "[Image attached]"
         | A2c_audio _ -> "[Audio attached]"
         | A2c_video _ -> "[Video attached]"
         | A2c_document _ -> "[Document attached]"
         | A2c_search_result (source, title, _, nested) ->
             a2c_search_result_visible_text
               (fun citations -> citations)
               source title nested
         | A2c_web_search_result (_, _, content) ->
             a2c_web_search_result_visible_text content
         | A2c_web_fetch_result (_, _, content) ->
             a2c_web_fetch_result_visible_text content
         | A2c_code_execution_result (block_type, _, _, content)
           ->
             a2c_code_execution_result_visible_text block_type
               content
         | A2c_tool_search_result (_, _, content) ->
             a2c_tool_search_result_visible_text content
         | A2c_server_tool_use (id, name, _, input) ->
             a2c_server_tool_use_visible_text id name input)
       parts)

(* result/stream text of a content value; a search_result
   part contributes its header + nested texts (its nested
   citations ride annotations separately), a
   web_search_tool_result part its source/error lines (its
   result objects ride annotations separately), a
   web_fetch_tool_result part its source line + fetched
   text (its content object rides annotations separately),
   a code_execution_tool_result part its result line +
   stdout/stderr (its content object rides annotations
   separately), a tool_search_tool_result part its
   tool-name line (its content object rides annotations
   separately), a server_tool_use part its plain line (the
   block rides annotations separately), a tool_result
   part its inner
   content *)
let rec a2c_content_value_text = function
  | Some (Json.String text) -> text
  | Some (Json.Array items) ->
      String.concat ""
        (List.map
           (fun item ->
             match get_string "type" item with
             | Some "search_result" -> (
                 match a2c_search_result_of_json item None with
                 | Some
                     (A2c_search_result
                        (source, title, _, nested)) ->
                     a2c_search_result_plain_text source title
                       nested
                 | _ -> "")
             | Some "web_search_tool_result" ->
                 a2c_web_search_result_plain_text
                   (get "content" item)
             | Some "web_fetch_tool_result" ->
                 a2c_web_fetch_result_plain_text
                   (get "content" item)
             | Some
                 ( ("code_execution_tool_result"
                   | "bash_code_execution_tool_result"
                   | "text_editor_code_execution_tool_result")
                   as block_type ) ->
                 a2c_code_execution_result_plain_text block_type
                   (get "content" item)
             | Some "tool_search_tool_result" ->
                 a2c_tool_search_result_plain_text
                   (get "content" item)
             | Some "server_tool_use" ->
                 a2c_server_tool_use_plain_text
                   (get_string "id" item)
                   (get_string "name" item)
                   (get "input" item)
             | Some "tool_result" ->
                 a2c_content_value_text (get "content" item)
             | _ ->
                 Option.value (get_string "text" item)
                   ~default:"")
           items)
  | _ -> ""

(* document/PDF blocks across the four wires: Anthropic
   {type:document, source:{type:base64|url, media_type, data|url},
   title}, Chat {type:file, file:{filename, file_data}},
   Responses {type:input_file, filename, file_data|file_url}.
   A bare file_id cannot cross protocols (the id is only
   meaningful to its issuer), so it degrades to a visible
   placeholder instead of vanishing silently. *)
let a2c_document_filename url filename =
  match filename with
  | Some name when name <> "" -> name
  | _ ->
      if contains_sub url "application/pdf" then "document.pdf"
      else "document.bin"

let a2c_document_of_json item cache =
  let context =
    match get_string "context" item with
    | Some text when text <> "" -> Some text
    | _ -> None
  in
  let citations =
    match get "citations" item with
    | Some citations -> get_bool "enabled" citations
    | None -> None
  in
  let filename =
    match get_string "filename" item with
    | Some _ as value -> value
    | None -> (
        match get_string "title" item with
        | Some _ as value -> value
        | None -> (
            match get "file" item with
            | Some file -> get_string "filename" file
            | None -> None))
  in
  let wrap_data media data =
    if String.length data > 5 && String.sub data 0 5 = "data:"
    then data
    else "data:" ^ media ^ ";base64," ^ data
  in
  let url =
    match get "source" item with
    | Some source -> (
        match get_string "url" source with
        | Some _ as value -> value
        | None -> (
            match get_string "data" source with
            | Some data ->
                let media =
                  Option.value
                    (get_string "media_type" source)
                    ~default:"application/pdf"
                in
                if get_string "type" source = Some "text" then
                  None
                else Some (wrap_data media data)
            | None -> None))
    | None -> (
        match get_string "file_url" item with
        | Some _ as value -> value
        | None -> (
            match get_string "file_data" item with
            | Some data ->
                Some (wrap_data "application/pdf" data)
            | None -> (
                match get "file" item with
                | Some file -> (
                    match get_string "file_data" file with
                    | Some data ->
                        Some (wrap_data "application/pdf" data)
                    | None -> get_string "file_url" file)
                | None -> get_string "url" item)))
  in
  match url with
  | Some url when url <> "" ->
      Some (A2c_document (url, filename, cache, context, citations))
  | _ -> (
      (* text document source: the body is plain text *)
      let text_body =
        match get "source" item with
        | Some source
          when get_string "type" source = Some "text" ->
            get_string "data" source
        | _ -> None
      in
      match text_body with
      | Some text when text <> "" ->
          let text =
            match context with
            | Some context -> context ^ "\n" ^ text
            | None -> text
          in
          Some (A2c_text (text, cache, []))
      | _ ->
          let file_id =
            match get_string "file_id" item with
            | Some _ as value -> value
            | None -> (
                match get "source" item with
                | Some source -> get_string "file_id" source
                | None -> (
                    match get "file" item with
                    | Some file -> get_string "file_id" file
                    | None -> None))
          in
          (match file_id with
           | Some _ ->
               Some
                 (A2c_text
                    ( "[Document attached: "
                      ^ a2c_document_filename "" filename
                      ^ "]",
                      cache, [] ))
           | None -> None))

(* audio blocks: Chat/Responses {type:input_audio,
   input_audio:{data, format}} with format wav|mp3, some
   clients {type:audio_url, audio_url:{url}} *)
let a2c_audio_mime_of_format = function
  | Some "mp3" -> "audio/mp3"
  | Some "mpeg" -> "audio/mp3"
  | Some format when format <> "" -> "audio/" ^ format
  | _ -> "audio/wav"

let a2c_audio_of_json item cache =
  let nested =
    match get "input_audio" item with
    | Some _ as value -> value
    | None -> get "audio" item
  in
  let field name =
    match nested with
    | Some nested -> (
        match get_string name nested with
        | Some _ as value -> value
        | None -> get_string name item)
    | None -> get_string name item
  in
  let url =
    match field "data" with
    | Some data when data <> "" ->
        if String.length data > 5 && String.sub data 0 5 = "data:"
        then Some data
        else
          Some
            ("data:"
            ^ a2c_audio_mime_of_format (field "format")
            ^ ";base64," ^ data)
    | _ -> (
        match get "audio_url" item with
        | Some (Json.String url) -> Some url
        | Some nested -> get_string "url" nested
        | None -> get_string "url" item)
  in
  match url with
  | Some url when url <> "" -> Some (A2c_audio (url, cache))
  | _ -> None

(* Chat/Responses wire audio block for a canonical audio
   part; input_audio carries raw base64 only, so a plain
   URL degrades to a visible placeholder with the URL *)
let a2c_input_audio_block url =
  if String.length url > 5 && String.sub url 0 5 = "data:" then
    match String.index_opt url ',' with
    | Some comma ->
        let meta = String.sub url 5 (comma - 5) in
        let media =
          match String.index_opt meta ';' with
          | Some semi -> String.sub meta 0 semi
          | None -> meta
        in
        let format =
          if contains_sub media "wav" then "wav"
          else if
            contains_sub media "mp3" || contains_sub media "mpeg"
          then "mp3"
          else if
            String.length media > 6
            && String.sub media 0 6 = "audio/"
          then String.sub media 6 (String.length media - 6)
          else "wav"
        in
        Json.Object
          [ ("type", Json.String "input_audio");
            ( "input_audio",
              Json.Object
                [ ( "data",
                    Json.String
                      (String.sub url (comma + 1)
                         (String.length url - comma - 1)) );
                  ("format", Json.String format) ] ) ]
    | None ->
        Json.Object
          [ ("type", Json.String "text");
            ("text", Json.String "[Audio attached]") ]
  else
    Json.Object
      [ ("type", Json.String "text");
        ("text", Json.String ("[Audio attached: " ^ url ^ "]")) ]

(* video blocks: Chat {type:video_url, video_url:{url}},
   some clients {type:input_video, input_video:{data,format}}
   or type video with a source url/data + media_type *)
let a2c_video_of_json item cache =
  let nested =
    match get "input_video" item with
    | Some _ as value -> value
    | None -> get "video" item
  in
  let field name =
    match nested with
    | Some nested -> (
        match get_string name nested with
        | Some _ as value -> value
        | None -> get_string name item)
    | None -> get_string name item
  in
  let url =
    match field "data" with
    | Some data when data <> "" ->
        if String.length data > 5 && String.sub data 0 5 = "data:"
        then Some data
        else
          let format =
            match field "format" with
            | Some format when format <> "" -> format
            | _ -> "mp4"
          in
          Some ("data:video/" ^ format ^ ";base64," ^ data)
    | _ -> (
        match get "video_url" item with
        | Some (Json.String url) -> Some url
        | Some nested -> get_string "url" nested
        | None -> (
            match get "source" item with
            | Some source -> (
                match get_string "url" source with
                | Some _ as value -> value
                | None -> (
                    match get_string "data" source with
                    | Some data when data <> "" ->
                        let media =
                          match get_string "media_type" source with
                          | Some _ as value -> value
                          | None -> get_string "mime_type" source
                        in
                        Some
                          ("data:"
                          ^ Option.value media ~default:"video/mp4"
                          ^ ";base64," ^ data)
                    | _ -> None))
            | None -> get_string "url" item))
  in
  match url with
  | Some url when url <> "" -> Some (A2c_video (url, cache))
  | _ -> None

(* Chat wire video block for a canonical video part *)
let a2c_video_url_block url =
  Json.Object
    [ ("type", Json.String "video_url");
      ("video_url", Json.Object [ ("url", Json.String url) ]) ]

(* Chat/Responses wire refusal block for a canonical
   refusal part (assistant messages only on those wires) *)
let a2c_refusal_block text =
  Json.Object
    [ ("type", Json.String "refusal");
      ("refusal", Json.String text) ]

(* wires without a video spelling carry a visible
   placeholder; a plain URL rides along, a data URI does
   not dump its base64 into the text *)
let a2c_video_placeholder url =
  if String.length url > 5 && String.sub url 0 5 = "data:" then
    "[Video attached]"
  else "[Video attached: " ^ url ^ "]"

(* Chat wire file block for a canonical document *)
let a2c_chat_file_block url filename =
  Json.Object
    [ ("type", Json.String "file");
      ( "file",
        Json.Object
          [ ( "filename",
              Json.String
                (a2c_document_filename url filename) );
            ("file_data", Json.String url) ] ) ]

(* wires without a document context field carry the context
   as a plain text part immediately before the document, so
   it reaches the model instead of vanishing; the Anthropic
   emit keeps the native context/citations fields instead *)
let a2c_expand_document_context messages =
  List.map
    (fun message ->
      { message with
        a2c_parts =
          List.concat_map
            (function
              | A2c_document
                  (url, filename, cache, Some context, citations)
                when context <> "" ->
                  [ A2c_text (context, None, []);
                    A2c_document
                      (url, filename, cache, None, citations) ]
              | part -> [ part ])
            message.a2c_parts })
    messages

(* parseContent (tool_result content). Anthropic image blocks
   ({type:image, source:{...}}) are also carried so
   canonicalToChat can repost them as a follow-up user
   image_url message; the reference parseContent drops that
   shape, which would lose tool-result images here. *)
let a2c_parse_content value =
  match value with
  | None | Some Json.Null -> []
  | Some (Json.String text) -> [ A2c_text (text, None, []) ]
  | Some (Json.Array items) ->
      List.filter_map
        (fun item ->
          match item with
          | Json.String text -> Some (A2c_text (text, None, []))
          | Json.Object _ ->
              let cache =
                match get "cache_control" item with
                | Some _ as control when a2c_truthy control ->
                    control
                | _ -> None
              in
              let text =
                match get_string "text" item with
                | Some _ as value -> value
                | None -> (
                    match get_string "output_text" item with
                    | Some _ as value -> value
                    | None -> get_string "input_text" item)
              in
              let kind = get_string "type" item in
              if kind = Some "refusal" then
                match get_string "refusal" item with
                | Some text when text <> "" ->
                    Some (A2c_refusal (text, cache))
                | _ -> None
              else if
                List.mem kind
                  [ Some "input_audio"; Some "audio";
                    Some "audio_url" ]
              then a2c_audio_of_json item cache
              else if
                List.mem kind
                  [ Some "video_url"; Some "input_video";
                    Some "video" ]
              then a2c_video_of_json item cache
              else if kind = Some "search_result" then
                a2c_search_result_of_json item cache
              else if kind = Some "web_search_tool_result" then
                a2c_web_search_result_of_json item cache
              else if kind = Some "web_fetch_tool_result" then
                a2c_web_fetch_result_of_json item cache
              else if
                match kind with
                | Some block_type ->
                    List.mem block_type
                      a2c_code_execution_block_types
                | None -> false
              then
                a2c_code_execution_result_of_json
                  (Option.get kind) item cache
              else if kind = Some "tool_search_tool_result" then
                a2c_tool_search_result_of_json item cache
              else if kind = Some "server_tool_use" then
                a2c_server_tool_use_of_json item cache
              else if
                List.mem kind
                  [ Some "document"; Some "file";
                    Some "input_file" ]
              then a2c_document_of_json item cache
              else if
                text <> None
                || List.mem kind
                     [ Some "text"; Some "input_text";
                       Some "output_text" ]
              then
                Some
                  (A2c_text
                     ( Option.value text ~default:"",
                       cache,
                       a2c_annotations_of item ))
              else
                let url =
                  match get_string "image_url" item with
                  | Some _ as value -> value
                  | None -> (
                      match get "image_url" item with
                      | Some nested -> (
                          match get_string "url" nested with
                          | Some _ as value -> value
                          | None -> get_string "url" item)
                      | None -> get_string "url" item)
                in
                let url =
                  match url with
                  | Some _ as value -> value
                  | None -> (
                      (* Anthropic image source *)
                      match get "source" item with
                      | Some source -> (
                          match get_string "url" source with
                          | Some _ as value -> value
                          | None -> (
                              match get_string "data" source with
                              | Some data ->
                                  let media =
                                    match
                                      get_string "media_type"
                                        source
                                    with
                                    | Some _ as value -> value
                                    | None ->
                                        get_string "mime_type"
                                          source
                                  in
                                  Some
                                    ("data:"
                                    ^ Option.value media
                                        ~default:"image/*"
                                    ^ ";base64," ^ data)
                              | None -> None))
                      | None -> None)
                in
                (match url with
                 | Some url when url <> "" ->
                     (* a source whose media is not an image
                        (e.g. application/pdf) is a document,
                        not an image with a wrong mime *)
                     if contains_sub url "data:audio/" then
                       Some (A2c_audio (url, cache))
                     else if contains_sub url "data:video/" then
                       Some (A2c_video (url, cache))
                     else if
                       String.length url > 5
                       && String.sub url 0 5 = "data:"
                       && not (contains_sub url "data:image/")
                     then
                       Some (A2c_document (url, None, cache, None, None))
                     else Some (A2c_image (url, cache))
                 | _ -> None)
          | _ -> None)
        items
  | Some other -> [ A2c_text (a2c_js_string other, None, []) ]

(* repairCanonicalToolPairs: a tool result with no pending
   call becomes a user message; calls left unanswered when
   the next non-tool message arrives (or at the end) get a
   synthetic tool result *)
let a2c_repair_tool_pairs messages =
  let out = ref [] in
  let pending = ref [] in
  let flush () =
    List.iter
      (fun id ->
        out :=
          {
            a2c_role = "tool";
            a2c_parts = [ A2c_text (synthetic_tool_result, None, []) ];
            a2c_tool_call_id = Some id;
            a2c_tool_calls = [];
          }
          :: !out)
      !pending;
    pending := []
  in
  List.iter
    (fun message ->
      if message.a2c_role = "tool" then begin
        let id =
          Option.value message.a2c_tool_call_id ~default:""
        in
        if id <> "" && List.mem id !pending then begin
          (* remove only the first matching pending call *)
          let rec remove_first = function
            | [] -> []
            | item :: rest ->
                if item = id then rest
                else item :: remove_first rest
          in
          pending := remove_first !pending;
          out := message :: !out
        end
        else
          out :=
            { message with
              a2c_role = "user";
              a2c_tool_call_id = None;
            }
            :: !out
      end
      else begin
        flush ();
        out := message :: !out;
        List.iter
          (fun call -> pending := !pending @ [ call.a2c_id ])
          message.a2c_tool_calls
      end)
    messages;
  flush ();
  List.rev !out

(* anthropicBudgetToEffort *)
let a2c_budget_effort thinking =
  if get_string "type" thinking <> Some "enabled" then None
  else
    let budget =
      match a2c_field_number "budget_tokens" thinking with
      | Some _ as value -> value
      | None -> (
          match get_string "budget_tokens" thinking with
          | Some text ->
              float_of_string_opt (String.trim text)
          | None -> None)
    in
    match budget with
    | Some budget when budget > 0.0 ->
        if budget <= 1024.0 then Some "low"
        else if budget <= 2048.0 then Some "medium"
        else if budget <= 4096.0 then Some "high"
        else Some "xhigh"
    | _ -> None

(* sanitizeResponsesEffort (incl. the SubQ Savant levels from
   modelCapabilities.ts): max/ultra map to xhigh, unknown
   levels are dropped instead of forwarded *)
let a2c_sanitize_effort model value =
  match value with
  | None -> None
  | Some value -> (
      let normalized =
        String.lowercase_ascii (String.trim value)
      in
      if normalized = "" then None
      else
        let base, _ = split_context_variant model in
        let lower = String.lowercase_ascii base in
        let subq =
          List.exists
            (fun suffix ->
              lower = suffix
              || Filename.check_suffix lower ("/" ^ suffix))
            [ "subq-savant-1.4"; "subq-savant-1-4";
              "subq-savant-latest" ]
        in
        if subq then
          if List.mem normalized [ "low"; "high"; "max" ] then
            Some normalized
          else None
        else if normalized = "max" || normalized = "ultra" then
          Some "xhigh"
        else if
          List.mem normalized
            [ "minimal"; "low"; "medium"; "high"; "xhigh" ]
        then Some normalized
        else None)

(* chatToolChoice: a string passes through, a named choice
   becomes a function choice, anything else (Anthropic
   {type:auto|any|none}) is dropped *)
let a2c_chat_tool_choice = function
  | Some (Json.String _ as value) -> Some value
  | Some json -> (
      match get_string "name" json with
      | Some name ->
          Some
            (Json.Object
               [ ("type", Json.String "function");
                 ( "function",
                   Json.Object
                     [ ("name", Json.String name) ] ) ])
      | None -> None)
  | None -> None

(* resolveCanonicalToolName against the request tool names *)
let a2c_resolve_tool_name tool_names raw =
  match raw with
  | None -> (
      match tool_names with [ only ] -> Some only | _ -> None)
  | Some raw ->
      if raw = "sa_vm_run" then
        match
          List.find_opt
            (fun name ->
              name = "mcp__sa_vm__sa_vm_run"
              || name = "mcp__sa-vm__sa_vm_run")
            tool_names
        with
        | Some _ as found -> found
        | None -> Some raw
      else if List.mem raw tool_names then Some raw
      else
        match
          List.find_opt
            (fun name ->
              name = "mcp__sa_vm__" ^ raw
              || name = "mcp__sa-vm__" ^ raw
              || Filename.check_suffix name ("__" ^ raw))
            tool_names
        with
        | Some _ as found -> found
        | None -> Some raw

(* anthropicRequestToCanonical + canonicalToChat.
   Returns (chat body, request tool names, stream flag), or
   None when the inbound body is not a JSON object. *)
let a2c_translate_request body model =
  match Json.parse body with
  | Ok (Json.Object _ as record) ->
      let instructions, system_cache =
        match get "system" record with
        | Some (Json.String text) -> (Some text, None)
        | Some (Json.Array blocks) ->
            let text =
              blocks
              |> List.filter_map (fun block ->
                     match get_string "text" block with
                     | Some text when text <> "" -> Some text
                     | _ -> None)
              |> String.concat "\n\n"
            in
            (* trailing system block cache_control *)
            let cache =
              List.fold_left
                (fun acc block ->
                  match get "cache_control" block with
                  | Some _ as control
                    when a2c_truthy control ->
                      control
                  | _ -> acc)
                None blocks
            in
            ((if text = "" then None else Some text), cache)
        | _ -> (None, None)
      in
      let messages = ref [] in
      let raw_messages =
        match get "messages" record with
        | Some (Json.Array items) -> items
        | _ -> []
      in
      List.iter
        (fun message ->
          let role =
            match get_string "role" message with
            | Some ("system" | "developer") -> "system"
            | Some "assistant" -> "assistant"
            | Some "tool" -> "tool"
            | _ -> "user"
          in
          let content =
            match get "content" message with
            | Some (Json.Array items) -> items
            | Some Json.Null | None ->
                [ Json.Object
                    [ ("type", Json.String "text");
                      ("text", Json.String "") ] ]
            | Some other ->
                [ Json.Object
                    [ ("type", Json.String "text");
                      ("text", Json.String (a2c_js_string other))
                    ] ]
          in
          let parts = ref [] in
          let tool_calls = ref [] in
          List.iter
            (fun part ->
              let cache =
                match get "cache_control" part with
                | Some _ as control when a2c_truthy control ->
                    control
                | _ -> None
              in
              match get_string "type" part with
              | Some ("text" | "thinking") ->
                  let text =
                    match get_string "text" part with
                    | Some _ as value -> value
                    | None -> get_string "thinking" part
                  in
                  let text = Option.value text ~default:"" in
                  let annotations = a2c_annotations_of part in
                  if text <> "" || annotations <> [] then
                    parts :=
                      A2c_text (text, cache, annotations)
                      :: !parts
              | Some ("image" | "image_url") ->
                  let source =
                    match get "source" part with
                    | Some Json.Null | None ->
                        Option.value (get "image_url" part)
                          ~default:Json.Null
                    | Some source -> source
                  in
                  let media =
                    match get_string "media_type" source with
                    | Some _ as value -> value
                    | None -> get_string "mime_type" source
                  in
                  let url =
                    match get_string "url" source with
                    | Some _ as value -> value
                    | None -> (
                        match get_string "url" part with
                        | Some _ as value -> value
                        | None -> (
                            match get_string "data" source with
                            | Some data ->
                                Some
                                  ("data:"
                                  ^ Option.value media
                                      ~default:"image/*"
                                  ^ ";base64," ^ data)
                            | None -> None))
                  in
                  (match url with
                   | Some url when url <> "" ->
                       parts := A2c_image (url, cache) :: !parts
                   | _ -> ())
              | Some
                  ( "document" | "input_audio" | "audio"
                  | "audio_url" | "video_url" | "input_video"
                  | "video" | "refusal" | "search_result"
                  | "web_search_tool_result"
                  | "web_fetch_tool_result"
                  | "code_execution_tool_result"
                  | "bash_code_execution_tool_result"
                  | "text_editor_code_execution_tool_result"
                  | "tool_search_tool_result"
                  | "server_tool_use" ) ->
                  let parsed =
                    a2c_parse_content (Some (Json.Array [ part ]))
                  in
                  parts := List.rev parsed @ !parts
              | Some "tool_use" ->
                  let input =
                    match get "input" part with
                    | Some Json.Null | None -> Json.Object []
                    | Some input -> input
                  in
                  tool_calls :=
                    {
                      a2c_id =
                        Option.value (get_string "id" part)
                          ~default:(a2c_uuid ());
                      a2c_name =
                        Option.value (get_string "name" part)
                          ~default:"tool";
                      a2c_arguments = Json.to_string input;
                    }
                    :: !tool_calls
              | Some "tool_result" ->
                  let content =
                    match get "content" part with
                    | Some Json.Null | None ->
                        Some (Json.String "")
                    | some -> some
                  in
                  messages :=
                    {
                      a2c_role = "tool";
                      a2c_parts = a2c_parse_content content;
                      a2c_tool_call_id =
                        Some
                          (Option.value
                             (get_string "tool_use_id" part)
                             ~default:"");
                      a2c_tool_calls = [];
                    }
                    :: !messages
              | _ -> ())
            content;
          let parts = List.rev !parts in
          let tool_calls = List.rev !tool_calls in
          if
            role <> "tool"
            && (parts <> [] || tool_calls <> [])
          then
            messages :=
              {
                a2c_role = role;
                a2c_parts = parts;
                a2c_tool_call_id = None;
                a2c_tool_calls = tool_calls;
              }
              :: !messages)
        raw_messages;
      let messages = List.rev !messages in
      let messages =
        if messages = [] then
          [ {
              a2c_role = "user";
              a2c_parts = [ A2c_text ("(empty request)", None, []) ];
              a2c_tool_call_id = None;
              a2c_tool_calls = [];
            } ]
        else messages
      in
      let messages =
        a2c_expand_server_tool_uses
          (a2c_expand_tool_search_results
             (a2c_expand_code_execution_results
                (a2c_expand_web_fetch_results
                   (a2c_expand_web_search_results
                      (a2c_expand_search_results
                         (a2c_expand_document_context
                            (a2c_repair_tool_pairs messages)))))))
      in
      let tools =
        match get "tools" record with
        | Some (Json.Array items) ->
            List.filter_map
              (fun tool ->
                match get_string "name" tool with
                | Some name when name <> "" ->
                    let schema =
                      match get "input_schema" tool with
                      | Some (Json.Object _ as schema) -> schema
                      | _ -> Json.Object []
                    in
                    Some
                      ( name,
                        Option.value
                          (get_string "description" tool)
                          ~default:"",
                        schema )
                | _ -> None)
              items
        | _ -> []
      in
      let thinking =
        Option.value (get "thinking" record)
          ~default:Json.Null
      in
      let output_config =
        Option.value (get "output_config" record)
          ~default:Json.Null
      in
      let effort =
        match get_string "effort" output_config with
        | Some _ as value -> value
        | None ->
            if get_string "type" thinking = Some "adaptive"
            then Some "medium"
            else a2c_budget_effort thinking
      in
      (* canonicalToChat *)
      let chat_messages = ref [] in
      (match instructions with
       | Some text when text <> "" ->
           let content =
             match system_cache with
             | Some cache ->
                 Json.Array
                   [ Json.Object
                       [ ("type", Json.String "text");
                         ("text", Json.String text);
                         ("cache_control", cache) ] ]
             | None -> Json.String text
           in
           chat_messages :=
             Json.Object
               [ ("role", Json.String "system");
                 ("content", content) ]
             :: !chat_messages
       | _ -> ());
      List.iter
        (fun message ->
          if message.a2c_role = "tool" then begin
            chat_messages :=
              Json.Object
                [ ("role", Json.String "tool");
                  ( "tool_call_id",
                    Json.String
                      (Option.value message.a2c_tool_call_id
                         ~default:"") );
                  ( "content",
                    Json.String
                      (a2c_content_text message.a2c_parts) ) ]
              :: !chat_messages;
            let media =
              List.filter_map
                (function
                  | A2c_image (url, _) ->
                      Some
                        (Json.Object
                           [ ("type", Json.String "image_url");
                             ( "image_url",
                               Json.Object
                                 [ ("url", Json.String url) ] )
                           ])
                  | A2c_audio (url, _) ->
                      Some (a2c_input_audio_block url)
                  | A2c_video (url, _) ->
                      Some (a2c_video_url_block url)
                  | A2c_document (url, filename, _, _, _) ->
                      Some (a2c_chat_file_block url filename)
                  | A2c_text _ | A2c_refusal _ | A2c_search_result _
                  | A2c_web_search_result _
                  | A2c_web_fetch_result _
                  | A2c_code_execution_result _
                  | A2c_tool_search_result _
                  | A2c_server_tool_use _ -> None)
                message.a2c_parts
            in
            if media <> [] then
              chat_messages :=
                Json.Object
                  [ ("role", Json.String "user");
                    ("content", Json.Array media) ]
                :: !chat_messages
          end
          else begin
            let has_image =
              List.exists
                (function
                  | A2c_image _ | A2c_audio _ | A2c_video _ | A2c_document _ ->
                      true
                  | A2c_refusal _ ->
                      message.a2c_role = "assistant"
                  | A2c_text (_, _, annotations) ->
                      annotations <> []
                  | A2c_search_result _ | A2c_web_search_result _
                  | A2c_web_fetch_result _
                  | A2c_code_execution_result _
                  | A2c_tool_search_result _
                  | A2c_server_tool_use _ -> true)
                message.a2c_parts
            in
            let content =
              if has_image then
                Json.Array
                  (List.map
                     (function
                       | A2c_refusal (text, _)
                         when message.a2c_role = "assistant" ->
                           a2c_refusal_block text
                       | A2c_refusal (text, cache) ->
                           a2c_chat_text_block text cache []
                       | A2c_text (text, cache, annotations) ->
                           a2c_chat_text_block text cache
                             annotations
                       | A2c_image (url, _) ->
                           Json.Object
                             [ ("type", Json.String "image_url");
                               ( "image_url",
                                 Json.Object
                                   [ ("url", Json.String url) ] )
                             ]
                       | A2c_audio (url, _) ->
                           a2c_input_audio_block url
                       | A2c_video (url, _) ->
                           a2c_video_url_block url
                       | A2c_document (url, filename, _, _, _) ->
                           a2c_chat_file_block url filename
                       | A2c_search_result
                           (source, title, cache, nested) ->
                           a2c_chat_text_block
                             (a2c_search_result_plain_text source
                                title nested)
                             cache
                             (a2c_search_result_citations nested)
                       | A2c_web_search_result (_, cache, content) ->
                           a2c_chat_text_block
                             (a2c_web_search_result_plain_text
                                content)
                             cache
                             (a2c_web_search_result_annotations
                                content)
                       | A2c_web_fetch_result (_, cache, content) ->
                           a2c_chat_text_block
                             (a2c_web_fetch_result_plain_text
                                content)
                             cache
                             (a2c_web_fetch_result_annotations
                                content)
                       | A2c_code_execution_result
                           (block_type, _, cache, content) ->
                           a2c_chat_text_block
                             (a2c_code_execution_result_plain_text
                                block_type content)
                             cache
                             (a2c_code_execution_result_annotations
                                content)
                       | A2c_tool_search_result (_, cache, content) ->
                           a2c_chat_text_block
                             (a2c_tool_search_result_plain_text
                                content)
                             cache
                             (a2c_tool_search_result_annotations
                                content)
                       | A2c_server_tool_use
                           (id, name, cache, input) ->
                           a2c_chat_text_block
                             (a2c_server_tool_use_plain_text id
                                name input)
                             cache
                             [ a2c_server_tool_use_annotation id
                                 name input ])
                     message.a2c_parts)
              else
                match message.a2c_parts with
                | A2c_text (_, Some cache, _) :: _ ->
                    Json.Array
                      [ Json.Object
                          [ ("type", Json.String "text");
                            ( "text",
                              Json.String
                                (a2c_content_text
                                   message.a2c_parts) );
                            ("cache_control", cache) ] ]
                | _ ->
                    Json.String
                      (a2c_content_text message.a2c_parts)
            in
            let content =
              if message.a2c_role = "user" then
                match content with
                | Json.String text
                  when String.trim text = "" ->
                    Json.String "(empty)"
                | Json.Array [] -> Json.String "(empty)"
                | content -> content
              else content
            in
            let entry =
              [ ("role", Json.String message.a2c_role);
                ("content", content) ]
              @
              if message.a2c_tool_calls = [] then []
              else
                [ ( "tool_calls",
                    Json.Array
                      (List.map
                         (fun call ->
                           Json.Object
                             [ ("id", Json.String call.a2c_id);
                               ("type", Json.String "function");
                               ( "function",
                                 Json.Object
                                   [ ( "name",
                                       Json.String call.a2c_name
                                     );
                                     ( "arguments",
                                       Json.String
                                         (a2c_normalized_arguments
                                            call.a2c_arguments)
                                     ) ] ) ])
                         message.a2c_tool_calls) ) ]
            in
            chat_messages := Json.Object entry :: !chat_messages
          end)
        messages;
      let stream = get_bool "stream" record = Some true in
      let fields =
        [ ("model", Json.String model);
          ("messages", Json.Array (List.rev !chat_messages));
          ("stream", Json.Bool stream) ]
      in
      let fields =
        if stream then
          fields
          @ [ ( "stream_options",
                Json.Object
                  [ ("include_usage", Json.Bool true) ] ) ]
        else fields
      in
      let fields =
        match a2c_sanitize_effort model effort with
        | Some effort ->
            fields
            @ [ ("reasoning_effort", Json.String effort) ]
        | None -> fields
      in
      let fields =
        match get "max_tokens" record with
        | Some _ as value when a2c_number value <> None ->
            let value = Option.get value in
            (* muse-spark floor in canonicalToChat *)
            let value =
              if
                String.length model >= 10
                && String.sub model 0 10 = "muse-spark"
              then
                match a2c_number (Some value) with
                | Some tokens when tokens < 512.0 ->
                    num_int 512
                | _ -> value
              else value
            in
            fields @ [ ("max_tokens", value) ]
        | _ -> fields
      in
      let fields =
        match get "temperature" record with
        | Some _ as value when a2c_number value <> None ->
            fields @ [ ("temperature", Option.get value) ]
        | _ -> fields
      in
      let fields =
        match get "top_p" record with
        | Some _ as value when a2c_number value <> None ->
            fields @ [ ("top_p", Option.get value) ]
        | _ -> fields
      in
      let fields =
        if tools = [] then fields
        else begin
          let seen = ref [] in
          let unique =
            List.filter
              (fun (name, _, _) ->
                if List.mem name !seen then false
                else begin
                  seen := name :: !seen;
                  true
                end)
              tools
          in
          let fields =
            fields
            @ [ ( "tools",
                  Json.Array
                    (List.map
                       (fun (name, description, schema) ->
                         Json.Object
                           [ ("type", Json.String "function");
                             ( "function",
                               Json.Object
                                 [ ("name", Json.String name);
                                   ( "description",
                                     Json.String description );
                                   ("parameters", schema) ] ) ])
                       unique) ) ]
          in
          match a2c_chat_tool_choice (get "tool_choice" record)
          with
          | Some choice -> fields @ [ ("tool_choice", choice) ]
          | None -> fields
        end
      in
      Some
        ( Json.to_string (Json.Object fields),
          List.map (fun (name, _, _) -> name) tools,
          stream )
  | _ -> None

(* chatResponseToCanonical + canonicalResultToAnthropic.
   None when the upstream body is not a JSON object (the
   caller then passes it through unchanged). *)
let a2c_translate_response raw fallback_model tool_names =
  match Json.parse raw with
  | Ok (Json.Object _ as parsed) ->
      let record =
        if
          get_bool "success" parsed = Some true
          &&
          match get "data" parsed with
          | Some (Json.Object _) -> true
          | _ -> false
        then Option.get (get "data" parsed)
        else parsed
      in
      let choice =
        match get "choices" record with
        | Some (Json.Array (first :: _)) -> first
        | _ -> Json.Null
      in
      let message =
        Option.value (get "message" choice) ~default:Json.Null
      in
      let tool_calls =
        match get "tool_calls" message with
        | Some (Json.Array items) ->
            List.map
              (fun call ->
                let fn =
                  Option.value (get "function" call)
                    ~default:Json.Null
                in
                let raw_name =
                  match get_string "name" fn with
                  | Some name when String.trim name <> "" ->
                      Some (String.trim name)
                  | _ -> (
                      match tool_names with
                      | [ only ] -> Some only
                      | _ -> Some "tool")
                in
                let name =
                  Option.value
                    (a2c_resolve_tool_name tool_names raw_name)
                    ~default:(Option.value raw_name ~default:"tool")
                in
                let id =
                  match get_string "id" call with
                  | Some id when String.trim id <> "" ->
                      String.trim id
                  | _ -> a2c_uuid ()
                in
                {
                  a2c_id = id;
                  a2c_name = name;
                  a2c_arguments =
                    a2c_normalized_arguments
                      (Option.value
                         (get_string "arguments" fn)
                         ~default:"");
                })
              items
        | _ -> []
      in
      let usage =
        Option.value (get "usage" record) ~default:Json.Null
      in
      let details =
        Option.value (get "prompt_tokens_details" usage)
          ~default:Json.Null
      in
      (* usage numbers keep their upstream token, as the
         reference re-emits the parsed number *)
      let number_field names json =
        List.find_map
          (fun name ->
            match get name json with
            | Some (Json.Number _ as value)
              when a2c_number (Some value) <> None ->
                Some value
            | _ -> None)
          names
      in
      let input_tokens =
        Option.value
          (number_field [ "prompt_tokens"; "input_tokens" ]
             usage)
          ~default:(num_int 0)
      in
      let output_tokens =
        Option.value
          (number_field
             [ "completion_tokens"; "output_tokens" ] usage)
          ~default:(num_int 0)
      in
      let cached = number_field [ "cached_tokens" ] details in
      let cache_write =
        number_field [ "cache_write_tokens" ] details
      in
      let reasoning =
        match get_string "reasoning_content" message with
        | Some _ as value -> value
        | None -> get_string "reasoning" message
      in
      let text = a2c_content_value_text (get "content" message) in
      let annotations =
        a2c_annotations_of message
        @ a2c_annotations_of_parts (get "content" message)
      in
      let content =
        (match reasoning with
         | Some reasoning when reasoning <> "" ->
             [ Json.Object
                 [ ("type", Json.String "thinking");
                   ("thinking", Json.String reasoning);
                   ("signature", Json.String "relay") ] ]
         | _ -> [])
        @ (if text <> "" || annotations <> [] then
             [ a2c_anthropic_text_block text annotations ]
           else [])
        @ List.map
            (fun call ->
              Json.Object
                [ ("type", Json.String "tool_use");
                  ("id", Json.String call.a2c_id);
                  ( "name",
                    Json.String
                      (if String.trim call.a2c_name = "" then
                         "tool"
                       else String.trim call.a2c_name) );
                  ( "input",
                    a2c_parse_arguments call.a2c_arguments ) ])
            tool_calls
      in
      let finish_reason = get_string "finish_reason" choice in
      let stop_reason =
        if tool_calls <> [] then "tool_use"
        else if
          finish_reason = Some "length"
          || finish_reason = Some "max_output_tokens"
        then "max_tokens"
        else "end_turn"
      in
      let usage_fields =
        [ ("input_tokens", input_tokens);
          ("output_tokens", output_tokens) ]
        @ (match cached with
           | Some value ->
               [ ("cache_read_input_tokens", value) ]
           | None -> [])
        @
        match cache_write with
        | Some value ->
            [ ("cache_creation_input_tokens", value) ]
        | None -> []
      in
      Some
        (Json.to_string
           (Json.Object
              [ ( "id",
                  Json.String
                    ("msg_" ^ secure_random_hex 16) );
                ("type", Json.String "message");
                ("role", Json.String "assistant");
                ( "model",
                  Json.String
                    (Option.value (get_string "model" record)
                       ~default:fallback_model) );
                ("content", Json.Array content);
                ("stop_reason", Json.String stop_reason);
                ("stop_sequence", Json.Null);
                ("usage", Json.Object usage_fields) ]))
  | _ -> None

(* upstreamErrorMessage for a chat error chunk *)
let a2c_upstream_error_message record =
  let from_error =
    match get "error" record with
    | Some error -> (
        match get_string "message" error with
        | Some _ as value -> value
        | None -> (
            match error with
            | Json.String text -> Some text
            | _ -> None))
    | None -> None
  in
  match from_error with
  | Some message -> message
  | None -> (
      match get_string "message" record with
      | Some message -> message
      | None -> "openai upstream request failed")

(* translateCanonicalEventsToAnthropic over chat chunks
   (chatChunkToCanonicalEvents): feed raw SSE lines, get
   Anthropic SSE text back. Tool blocks are accumulated and
   emitted at the end with one input_json_delta, as in the
   reference. *)
type a2c_stream = {
  a2c_model : string;
  a2c_tool_names : string list;
  mutable a2c_next_block : int;
  mutable a2c_active_block : int option;
  mutable a2c_closed_blocks : int list;
  mutable a2c_text_block : int option;
  mutable a2c_thinking_block : int option;
  (* (index, id option, name option, arguments) in first-seen
     order *)
  mutable a2c_tool_blocks :
    (int * string option * string option * string) list;
  mutable a2c_input_tokens : float;
  mutable a2c_output_tokens : float;
  mutable a2c_cached_tokens : float;
  mutable a2c_cache_write_tokens : float;
  mutable a2c_finish_reason : string option;
  mutable a2c_failed : bool;
  mutable a2c_done : bool;
  mutable a2c_frame_data : string list;
}

let a2c_sse_event kind fields =
  "event: " ^ kind ^ "\ndata: "
  ^ Json.to_string
      (Json.Object (("type", Json.String kind) :: fields))
  ^ "\n\n"

let a2c_stream_create model tool_names =
  let state =
    {
      a2c_model = model;
      a2c_tool_names = tool_names;
      a2c_next_block = 0;
      a2c_active_block = None;
      a2c_closed_blocks = [];
      a2c_text_block = None;
      a2c_thinking_block = None;
      a2c_tool_blocks = [];
      a2c_input_tokens = 0.0;
      a2c_output_tokens = 0.0;
      a2c_cached_tokens = 0.0;
      a2c_cache_write_tokens = 0.0;
      a2c_finish_reason = None;
      a2c_failed = false;
      a2c_done = false;
      a2c_frame_data = [];
    }
  in
  let start =
    a2c_sse_event "message_start"
      [ ( "message",
          Json.Object
            [ ("id", Json.String ("msg_" ^ secure_random_hex 16));
              ("type", Json.String "message");
              ("role", Json.String "assistant");
              ("model", Json.String model);
              ("content", Json.Array []);
              ("stop_reason", Json.Null);
              ("stop_sequence", Json.Null);
              ( "usage",
                Json.Object
                  [ ("input_tokens", num_int 0);
                    ("output_tokens", num_int 0);
                    ("cache_read_input_tokens", num_int 0);
                    ("cache_creation_input_tokens", num_int 0) ]
              ) ] ) ]
  in
  (state, start)

let a2c_stream_dispatch state data =
  if state.a2c_failed || state.a2c_done then ""
  else if data = "[DONE]" then begin
    state.a2c_done <- true;
    ""
  end
  else
    let record =
      match Json.parse data with
      | Ok (Json.Object _ as json) -> json
      | _ -> Json.Object []
    in
    let record =
      if
        get_bool "success" record = Some true
        &&
        match get "data" record with
        | Some (Json.Object _) -> true
        | _ -> false
      then Option.get (get "data" record)
      else record
    in
    if a2c_truthy (get "error" record) then begin
      state.a2c_failed <- true;
      a2c_sse_event "error"
        [ ( "error",
            Json.Object
              [ ("type", Json.String "api_error");
                ( "message",
                  Json.String
                    (a2c_upstream_error_message record) ) ] ) ]
    end
    else begin
      let out = Buffer.create 1024 in
      let close_block index =
        match index with
        | Some index
          when not (List.mem index state.a2c_closed_blocks) ->
            Buffer.add_string out
              (a2c_sse_event "content_block_stop"
                 [ ("index", num_int index) ]);
            state.a2c_closed_blocks <-
              index :: state.a2c_closed_blocks;
            if state.a2c_active_block = Some index then
              state.a2c_active_block <- None
        | _ -> ()
      in
      let start_block kind fields =
        close_block state.a2c_active_block;
        let index = state.a2c_next_block in
        state.a2c_next_block <- index + 1;
        Buffer.add_string out
          (a2c_sse_event "content_block_start"
             [ ("index", num_int index);
               ( "content_block",
                 Json.Object
                   (("type", Json.String kind) :: fields) ) ]);
        state.a2c_active_block <- Some index;
        index
      in
      let choice =
        match get "choices" record with
        | Some (Json.Array (first :: _)) -> first
        | _ -> Json.Null
      in
      let delta =
        Option.value (get "delta" choice) ~default:Json.Null
      in
      (* metadata *)
      let usage =
        Option.value (get "usage" record) ~default:Json.Null
      in
      let finish_reason = get_string "finish_reason" choice in
      if
        get_string "model" record <> None
        || fields_of usage <> []
        || (match finish_reason with
            | Some reason -> reason <> ""
            | None -> false)
      then begin
        (match a2c_field_number "prompt_tokens" usage with
         | Some value -> state.a2c_input_tokens <- value
         | None -> ());
        (match a2c_field_number "completion_tokens" usage with
         | Some value -> state.a2c_output_tokens <- value
         | None -> ());
        let details =
          Option.value (get "prompt_tokens_details" usage)
            ~default:Json.Null
        in
        (match a2c_field_number "cached_tokens" details with
         | Some value -> state.a2c_cached_tokens <- value
         | None -> ());
        (match
           a2c_field_number "cache_write_tokens" details
         with
         | Some value -> state.a2c_cache_write_tokens <- value
         | None -> ());
        match finish_reason with
        | Some _ as reason -> state.a2c_finish_reason <- reason
        | None -> ()
      end;
      let ensure_text_block () =
        match state.a2c_text_block with
        | Some index
          when not (List.mem index state.a2c_closed_blocks) ->
            index
        | _ ->
            let index =
              start_block "text" [ ("text", Json.String "") ]
            in
            state.a2c_text_block <- Some index;
            index
      in
      let text = a2c_content_value_text (get "content" delta) in
      if text <> "" then begin
        let index = ensure_text_block () in
        Buffer.add_string out
          (a2c_sse_event "content_block_delta"
             [ ("index", num_int index);
               ( "delta",
                 Json.Object
                   [ ("type", Json.String "text_delta");
                     ("text", Json.String text) ] ) ])
      end;
      (* delta annotations: native Anthropic citations
         stream back as citations_delta on the text block,
         the rest as a visible citation line *)
      let annotations =
        a2c_annotations_of delta
        @ a2c_annotations_of_parts (get "content" delta)
      in
      List.iter
        (fun annotation ->
          let had_text_block =
            match state.a2c_text_block with
            | Some index ->
                not (List.mem index state.a2c_closed_blocks)
            | None -> false
          in
          let index = ensure_text_block () in
          if a2c_is_anthropic_citation annotation then
            Buffer.add_string out
              (a2c_sse_event "content_block_delta"
                 [ ("index", num_int index);
                   ( "delta",
                     Json.Object
                       [ ( "type",
                           Json.String "citations_delta" );
                         ("citation", annotation) ] ) ])
          else
            Buffer.add_string out
              (a2c_sse_event "content_block_delta"
                 [ ("index", num_int index);
                   ( "delta",
                     Json.Object
                       [ ("type", Json.String "text_delta");
                         ( "text",
                           Json.String
                             ((if had_text_block then "\n"
                               else "")
                             ^ a2c_annotation_citation
                                 annotation) ) ] ) ]))
        annotations;
      let reasoning =
        match get_string "reasoning_content" delta with
        | Some _ as value -> value
        | None -> get_string "reasoning" delta
      in
      (match reasoning with
       | Some reasoning when reasoning <> "" ->
           let index =
             match state.a2c_thinking_block with
             | Some index
               when not
                      (List.mem index
                         state.a2c_closed_blocks) ->
                 index
             | _ ->
                 let index =
                   start_block "thinking"
                     [ ("thinking", Json.String "");
                       ("signature", Json.String "") ]
                 in
                 state.a2c_thinking_block <- Some index;
                 index
           in
           Buffer.add_string out
             (a2c_sse_event "content_block_delta"
                [ ("index", num_int index);
                  ( "delta",
                    Json.Object
                      [ ("type", Json.String "thinking_delta");
                        ("thinking", Json.String reasoning) ] ) ])
       | _ -> ());
      (match get "tool_calls" delta with
       | Some (Json.Array calls) ->
           List.iter
             (fun call ->
               let fn =
                 Option.value (get "function" call)
                   ~default:Json.Null
               in
               let index =
                 int_of_float
                   (Option.value
                      (a2c_field_number "index" call)
                      ~default:0.0)
               in
               let id = get_string "id" call in
               let raw_name =
                 match get_string "name" fn with
                 | Some name when String.trim name <> "" ->
                     Some (String.trim name)
                 | _ -> (
                     match state.a2c_tool_names with
                     | [ only ] -> Some only
                     | _ -> None)
               in
               let name =
                 a2c_resolve_tool_name state.a2c_tool_names
                   raw_name
               in
               let arguments = get_string "arguments" fn in
               let has_start =
                 (match id with
                  | Some id -> id <> ""
                  | None -> false)
                 || name <> None
               in
               let has_delta =
                 match arguments with
                 | Some arguments -> arguments <> ""
                 | None -> false
               in
               if has_start || has_delta then begin
                 let existing =
                   List.find_opt
                     (fun (tool_index, _, _, _) ->
                       tool_index = index)
                     state.a2c_tool_blocks
                 in
                 let _, old_id, old_name, old_arguments =
                   Option.value existing
                     ~default:(index, None, None, "")
                 in
                 let entry =
                   ( index,
                     (match id with
                      | Some _ as value -> value
                      | None -> old_id),
                     (match name with
                      | Some _ as value -> value
                      | None -> old_name),
                     old_arguments
                     ^ Option.value arguments ~default:"" )
                 in
                 state.a2c_tool_blocks <-
                   (match existing with
                    | Some _ ->
                        List.map
                          (fun ((tool_index, _, _, _) as item) ->
                            if tool_index = index then entry
                            else item)
                          state.a2c_tool_blocks
                    | None -> state.a2c_tool_blocks @ [ entry ])
               end)
             calls
       | _ -> ());
      Buffer.contents out
    end

(* Feed one raw SSE line (without the newline); frames are
   dispatched on the blank line, data lines joined, as in
   the reference consumeSse / dispatchSseFrame. *)
let a2c_stream_feed_line state line =
  let line =
    let len = String.length line in
    if len > 0 && line.[len - 1] = '\r' then
      String.sub line 0 (len - 1)
    else line
  in
  if line = "" then begin
    match state.a2c_frame_data with
    | [] -> ""
    | data ->
        state.a2c_frame_data <- [];
        a2c_stream_dispatch state
          (String.concat "\n" (List.rev data))
  end
  else if
    String.length line >= 5 && String.sub line 0 5 = "data:"
  then begin
    let payload =
      String.trim (String.sub line 5 (String.length line - 5))
    in
    state.a2c_frame_data <- payload :: state.a2c_frame_data;
    ""
  end
  else ""

let a2c_stream_flush_frame state =
  match state.a2c_frame_data with
  | [] -> ""
  | data ->
      state.a2c_frame_data <- [];
      a2c_stream_dispatch state
        (String.concat "\n" (List.rev data))

let a2c_stream_failed state = state.a2c_failed

(* End of upstream stream: flush a pending frame, then tool
   blocks, message_delta and message_stop (nothing after an
   upstream error event). *)
let a2c_stream_finish state =
  let flushed = a2c_stream_flush_frame state in
  if state.a2c_failed then flushed
  else begin
    let out = Buffer.create 1024 in
    Buffer.add_string out flushed;
    let close_block index =
      match index with
      | Some index
        when not (List.mem index state.a2c_closed_blocks) ->
          Buffer.add_string out
            (a2c_sse_event "content_block_stop"
               [ ("index", num_int index) ]);
          state.a2c_closed_blocks <-
            index :: state.a2c_closed_blocks;
          if state.a2c_active_block = Some index then
            state.a2c_active_block <- None
      | _ -> ()
    in
    close_block state.a2c_active_block;
    List.iter
      (fun (_, id, name, arguments) ->
        let index = state.a2c_next_block in
        state.a2c_next_block <- index + 1;
        Buffer.add_string out
          (a2c_sse_event "content_block_start"
             [ ("index", num_int index);
               ( "content_block",
                 Json.Object
                   [ ("type", Json.String "tool_use");
                     ( "id",
                       Json.String
                         (Option.value id
                            ~default:
                              ("toolu_"
                              ^ secure_random_hex 16)) );
                     ( "name",
                       Json.String
                         (Option.value name ~default:"tool") );
                     ("input", Json.Object []) ] ) ]);
        state.a2c_active_block <- Some index;
        if arguments <> "" then
          Buffer.add_string out
            (a2c_sse_event "content_block_delta"
               [ ("index", num_int index);
                 ( "delta",
                   Json.Object
                     [ ("type", Json.String "input_json_delta");
                       ("partial_json", Json.String arguments) ]
                 ) ]);
        close_block (Some index))
      state.a2c_tool_blocks;
    let stop_reason =
      if state.a2c_tool_blocks <> [] then "tool_use"
      else if
        List.mem state.a2c_finish_reason
          [ Some "length"; Some "max_tokens";
            Some "incomplete" ]
      then "max_tokens"
      else "end_turn"
    in
    Buffer.add_string out
      (a2c_sse_event "message_delta"
         [ ( "delta",
             Json.Object
               [ ("stop_reason", Json.String stop_reason);
                 ("stop_sequence", Json.Null) ] );
           ( "usage",
             Json.Object
               [ ( "input_tokens",
                   num_float
                     state.a2c_input_tokens );
                 ( "output_tokens",
                   num_float
                     state.a2c_output_tokens );
                 ( "cache_read_input_tokens",
                   num_float
                     state.a2c_cached_tokens );
                 ( "cache_creation_input_tokens",
                   num_float state.a2c_cache_write_tokens ) ]
             ) ]);
    Buffer.add_string out (a2c_sse_event "message_stop" []);
    Buffer.contents out
  end

(* ---- generic canonical cross-protocol translation
   (reference relayProtocolGateway.ts canonical layer):
   inbound Anthropic / Responses / Chat, outbound
   Anthropic / Responses / Chat / Gemini. Gemini is
   outbound-only. Chat inbound to a Responses group
   downgrades to the Chat wire upstream, as in the
   reference. The Anthropic->Chat pair above keeps its
   dedicated path; every other mismatched pair goes
   through here instead of the old mismatch 400. ---- *)

type xp_request = {
  xp_model : string;
  xp_instructions : string option;
  xp_messages : a2c_message list;
  xp_tools : (string * string * Json.t) list;
  xp_tool_choice : Json.t option;
  xp_stream : bool;
  xp_max_tokens : Json.t option;
  xp_temperature : Json.t option;
  xp_top_p : Json.t option;
  xp_effort : string option;
}

type xp_result = {
  xp_r_model : string;
  xp_r_text : string;
  (* citation objects verbatim: Anthropic native citations,
     Chat/Responses annotations, and/or Gemini
     citationMetadata citationSources on the result text *)
  xp_r_annotations : Json.t list;
  xp_r_reasoning : string option;
  xp_r_tool_calls : a2c_tool_call list;
  xp_r_input_tokens : Json.t;
  xp_r_output_tokens : Json.t;
  xp_r_cached : Json.t option;
  xp_r_cache_write : Json.t option;
  xp_r_finish : string option;
}

let xp_number_field names json =
  List.find_map
    (fun name ->
      match get name json with
      | Some (Json.Number _ as value)
        when a2c_number (Some value) <> None ->
          Some value
      | _ -> None)
    names

let xp_parts_of_content value = a2c_parse_content value

let xp_tool_of_json tool =
  let fn =
    match get "function" tool with
    | Some (Json.Object _ as fn) -> fn
    | _ -> tool
  in
  match get_string "name" fn with
  | Some name when name <> "" ->
      let schema =
        match get "parameters" fn with
        | Some (Json.Object _ as schema) -> schema
        | _ -> (
            match get "input_schema" fn with
            | Some (Json.Object _ as schema) -> schema
            | _ -> Json.Object [])
      in
      Some
        ( name,
          Option.value (get_string "description" fn) ~default:"",
          schema )
  | _ -> None

let xp_tools_of record =
  match get "tools" record with
  | Some (Json.Array items) -> List.filter_map xp_tool_of_json items
  | _ -> []

let xp_parse_anthropic record model =
  (* reuse the a2c request parse by translating to chat is
     lossy for instructions; parse directly, mirroring
     anthropicRequestToCanonical *)
  let instructions =
    match get "system" record with
    | Some (Json.String text) when text <> "" -> Some text
    | Some (Json.Array blocks) ->
        let text =
          blocks
          |> List.filter_map (fun block ->
                 match get_string "text" block with
                 | Some text when text <> "" -> Some text
                 | _ -> None)
          |> String.concat "\n\n"
        in
        if text = "" then None else Some text
    | _ -> None
  in
  let messages = ref [] in
  let raw =
    match get "messages" record with
    | Some (Json.Array items) -> items
    | _ -> []
  in
  List.iter
    (fun message ->
      let role =
        match get_string "role" message with
        | Some "assistant" -> "assistant"
        | Some ("system" | "developer") -> "system"
        | _ -> "user"
      in
      let content =
        match get "content" message with
        | Some (Json.Array items) -> items
        | Some (Json.String text) ->
            [ Json.Object
                [ ("type", Json.String "text");
                  ("text", Json.String text) ] ]
        | _ -> []
      in
      let parts = ref [] in
      let tool_calls = ref [] in
      List.iter
        (fun part ->
          match get_string "type" part with
          | Some ("text" | "thinking") ->
              let text =
                match get_string "text" part with
                | Some _ as v -> v
                | None -> get_string "thinking" part
              in
              let annotations = a2c_annotations_of part in
              (match text with
               | Some text
                 when text <> "" || annotations <> [] ->
                   parts :=
                      A2c_text (text, None, annotations)
                      :: !parts
               | _ -> ())
          | Some
              ( "image" | "image_url" | "document"
              | "input_audio" | "audio" | "audio_url"
              | "video_url" | "input_video" | "video"
              | "refusal" | "search_result"
              | "web_search_tool_result"
              | "web_fetch_tool_result"
              | "code_execution_tool_result"
              | "bash_code_execution_tool_result"
              | "text_editor_code_execution_tool_result"
              | "tool_search_tool_result"
              | "server_tool_use" )
              ->
              let parsed =
                a2c_parse_content (Some (Json.Array [ part ]))
              in
              parts := List.rev parsed @ !parts
          | Some "tool_use" ->
              tool_calls :=
                { a2c_id =
                    Option.value (get_string "id" part)
                      ~default:(a2c_uuid ());
                  a2c_name =
                    Option.value (get_string "name" part)
                      ~default:"tool";
                  a2c_arguments =
                    Json.to_string
                      (match get "input" part with
                       | Some Json.Null | None -> Json.Object []
                       | Some input -> input) }
                :: !tool_calls
          | Some "tool_result" ->
              messages :=
                { a2c_role = "tool";
                  a2c_parts =
                    a2c_parse_content (get "content" part);
                  a2c_tool_call_id =
                    Some
                      (Option.value
                         (get_string "tool_use_id" part)
                         ~default:"");
                  a2c_tool_calls = [] }
                :: !messages
          | _ -> ())
        content;
      let parts = List.rev !parts in
      let tool_calls = List.rev !tool_calls in
      if parts <> [] || tool_calls <> [] then
        messages :=
          { a2c_role = role; a2c_parts = parts;
            a2c_tool_call_id = None; a2c_tool_calls = tool_calls }
          :: !messages)
    raw;
  let thinking =
    Option.value (get "thinking" record) ~default:Json.Null
  in
  let output_config =
    Option.value (get "output_config" record) ~default:Json.Null
  in
  let effort =
    match get_string "effort" output_config with
    | Some _ as v -> v
    | None ->
        if get_string "type" thinking = Some "adaptive" then
          Some "medium"
        else a2c_budget_effort thinking
  in
  { xp_model = model; xp_instructions = instructions;
    xp_messages = a2c_repair_tool_pairs (List.rev !messages);
    xp_tools = xp_tools_of record;
    xp_tool_choice = get "tool_choice" record;
    xp_stream = get_bool "stream" record = Some true;
    xp_max_tokens = xp_number_field [ "max_tokens" ] record;
    xp_temperature = xp_number_field [ "temperature" ] record;
    xp_top_p = xp_number_field [ "top_p" ] record;
    xp_effort = effort }

let xp_parse_chat record model =
  let messages = ref [] in
  let instructions = ref None in
  let raw =
    match get "messages" record with
    | Some (Json.Array items) -> items
    | _ -> []
  in
  List.iter
    (fun message ->
      let role =
        Option.value (get_string "role" message) ~default:"user"
      in
      if role = "system" || role = "developer" then begin
        let text =
          a2c_content_text (xp_parts_of_content (get "content" message))
        in
        if text <> "" then
          instructions :=
            Some
              (match !instructions with
               | Some prev -> prev ^ "\n\n" ^ text
               | None -> text)
      end
      else if role = "tool" || role = "function" then
        messages :=
          { a2c_role = "tool";
            a2c_parts = xp_parts_of_content (get "content" message);
            a2c_tool_call_id =
              (match get_string "tool_call_id" message with
               | Some _ as v -> v
               | None -> get_string "name" message);
            a2c_tool_calls = [] }
          :: !messages
      else begin
        let tool_calls =
          match get "tool_calls" message with
          | Some (Json.Array calls) ->
              List.map
                (fun call ->
                  let fn =
                    Option.value (get "function" call)
                      ~default:Json.Null
                  in
                  { a2c_id =
                      Option.value (get_string "id" call)
                        ~default:(a2c_uuid ());
                    a2c_name =
                      Option.value (get_string "name" fn)
                        ~default:"tool";
                    a2c_arguments =
                      a2c_normalized_arguments
                        (Option.value
                           (get_string "arguments" fn)
                           ~default:"") })
                calls
          | _ -> []
        in
        let parts = xp_parts_of_content (get "content" message) in
        if parts <> [] || tool_calls <> [] then
          messages :=
            { a2c_role =
                (if role = "assistant" then "assistant" else "user");
              a2c_parts = parts; a2c_tool_call_id = None;
              a2c_tool_calls = tool_calls }
            :: !messages
      end)
    raw;
  { xp_model = model; xp_instructions = !instructions;
    xp_messages = a2c_repair_tool_pairs (List.rev !messages);
    xp_tools = xp_tools_of record;
    xp_tool_choice = get "tool_choice" record;
    xp_stream = get_bool "stream" record = Some true;
    xp_max_tokens =
      xp_number_field [ "max_tokens"; "max_completion_tokens" ]
        record;
    xp_temperature = xp_number_field [ "temperature" ] record;
    xp_top_p = xp_number_field [ "top_p" ] record;
    xp_effort = get_string "reasoning_effort" record }

let xp_parse_responses record model =
  let instructions = get_string "instructions" record in
  let messages = ref [] in
  let push role parts tool_calls =
    if parts <> [] || tool_calls <> [] then
      messages :=
        { a2c_role = role; a2c_parts = parts;
          a2c_tool_call_id = None; a2c_tool_calls = tool_calls }
        :: !messages
  in
  (match get "input" record with
   | Some (Json.String text) ->
       push "user" [ A2c_text (text, None, []) ] []
   | Some (Json.Array items) ->
       List.iter
         (fun item ->
           match get_string "type" item with
           | Some ("function_call" | "custom_tool_call") ->
               let arguments =
                 match get_string "arguments" item with
                 | Some args -> a2c_normalized_arguments args
                 | None ->
                     Json.to_string
                       (Json.Object
                          [ ( "input",
                              Json.String
                                (Option.value
                                   (get_string "input" item)
                                   ~default:"") ) ])
               in
               push "assistant" []
                 [ { a2c_id =
                       (match get_string "call_id" item with
                        | Some _ as v -> Option.get v
                        | None ->
                            Option.value (get_string "id" item)
                              ~default:(a2c_uuid ()));
                     a2c_name =
                       Option.value (get_string "name" item)
                         ~default:"tool";
                     a2c_arguments = arguments } ]
           | Some
               ("function_call_output" | "custom_tool_call_output") ->
               messages :=
                 { a2c_role = "tool";
                   a2c_parts =
                     xp_parts_of_content (get "output" item);
                   a2c_tool_call_id = get_string "call_id" item;
                   a2c_tool_calls = [] }
                 :: !messages
           | Some "reasoning" -> ()
           | Some
               ( "server_tool_use" | "web_fetch_tool_result"
               | "code_execution_tool_result"
               | "bash_code_execution_tool_result"
               | "text_editor_code_execution_tool_result"
               | "tool_search_tool_result" ) ->
               push "assistant"
                 (xp_parts_of_content
                    (Some (Json.Array [ item ])))
                 []
           | _ ->
               let role =
                 match get_string "role" item with
                 | Some "assistant" -> "assistant"
                 | Some ("system" | "developer") -> "system"
                 | _ -> "user"
               in
               let parts =
                 xp_parts_of_content (get "content" item)
               in
               if role = "system" then
                 push "system" parts []
               else push role parts [])
         items
   | _ -> ());
  let reasoning =
    Option.value (get "reasoning" record) ~default:Json.Null
  in
  { xp_model = model; xp_instructions = instructions;
    xp_messages = a2c_repair_tool_pairs (List.rev !messages);
    xp_tools = xp_tools_of record;
    xp_tool_choice = get "tool_choice" record;
    xp_stream = get_bool "stream" record = Some true;
    xp_max_tokens =
      xp_number_field [ "max_output_tokens"; "max_tokens" ] record;
    xp_temperature = xp_number_field [ "temperature" ] record;
    xp_top_p = xp_number_field [ "top_p" ] record;
    xp_effort = get_string "effort" reasoning }

let xp_parse_request inbound body model =
  match Json.parse body with
  | Ok (Json.Object _ as record) ->
      Some
        (match inbound with
         | "anthropic" -> xp_parse_anthropic record model
         | "openai-response" -> xp_parse_responses record model
         | _ -> xp_parse_chat record model)
  | _ -> None

let xp_unique_tools tools =
  let seen = ref [] in
  List.filter
    (fun (name, _, _) ->
      if List.mem name !seen then false
      else begin
        seen := name :: !seen;
        true
      end)
    tools

let xp_emit_chat req =
  let req =
    { req with
      xp_messages =
        a2c_expand_server_tool_uses
          (a2c_expand_tool_search_results
             (a2c_expand_code_execution_results
                (a2c_expand_web_fetch_results
                   (a2c_expand_web_search_results
                      (a2c_expand_search_results
                         (a2c_expand_document_context
                            req.xp_messages)))))) }
  in
  let messages = ref [] in
  (match req.xp_instructions with
   | Some text when text <> "" ->
       messages :=
         Json.Object
           [ ("role", Json.String "system");
             ("content", Json.String text) ]
         :: !messages
   | _ -> ());
  List.iter
    (fun message ->
      if message.a2c_role = "tool" then begin
        messages :=
          Json.Object
            [ ("role", Json.String "tool");
              ( "tool_call_id",
                Json.String
                  (Option.value message.a2c_tool_call_id
                     ~default:"") );
              ( "content",
                Json.String (a2c_content_text message.a2c_parts) ) ]
          :: !messages;
        (* chat tool messages are text-only on the wire;
           tool-result images ride a follow-up user message,
           mirroring canonicalToChat in the a2c path *)
        let media =
          List.filter_map
            (function
              | A2c_image (url, _) ->
                  Some
                    (Json.Object
                       [ ("type", Json.String "image_url");
                         ( "image_url",
                           Json.Object
                             [ ("url", Json.String url) ] ) ])
              | A2c_audio (url, _) ->
                  Some (a2c_input_audio_block url)
              | A2c_video (url, _) ->
                  Some (a2c_video_url_block url)
              | A2c_document (url, filename, _, _, _) ->
                  Some (a2c_chat_file_block url filename)
              | A2c_text _ | A2c_refusal _ | A2c_search_result _
              | A2c_web_search_result _ | A2c_web_fetch_result _
              | A2c_code_execution_result _
              | A2c_tool_search_result _
              | A2c_server_tool_use _ -> None)
            message.a2c_parts
        in
        if media <> [] then
          messages :=
            Json.Object
              [ ("role", Json.String "user");
                ("content", Json.Array media) ]
            :: !messages
      end
      else begin
        let has_image =
          List.exists
            (function
              | A2c_image _ | A2c_audio _ | A2c_video _ | A2c_document _ -> true
              | A2c_refusal _ -> message.a2c_role = "assistant"
              | A2c_text (_, _, annotations) ->
                  annotations <> []
              | A2c_search_result _ | A2c_web_search_result _
              | A2c_web_fetch_result _
              | A2c_code_execution_result _
              | A2c_tool_search_result _
              | A2c_server_tool_use _ -> true)
            message.a2c_parts
        in
        let content =
          if has_image then
            Json.Array
              (List.map
                 (function
                   | A2c_refusal (text, _)
                     when message.a2c_role = "assistant" ->
                       a2c_refusal_block text
                   | A2c_refusal (text, _) ->
                       a2c_chat_text_block text None []
                   | A2c_text (text, _, annotations) ->
                       a2c_chat_text_block text None annotations
                   | A2c_image (url, _) ->
                       Json.Object
                         [ ("type", Json.String "image_url");
                           ( "image_url",
                             Json.Object
                               [ ("url", Json.String url) ] ) ]
                   | A2c_audio (url, _) ->
                       a2c_input_audio_block url
                   | A2c_video (url, _) ->
                       a2c_video_url_block url
                   | A2c_document (url, filename, _, _, _) ->
                       a2c_chat_file_block url filename
                   | A2c_search_result (source, title, _, nested) ->
                       a2c_chat_text_block
                         (a2c_search_result_plain_text source title
                            nested)
                         None
                         (a2c_search_result_citations nested)
                   | A2c_web_search_result (_, _, content) ->
                       a2c_chat_text_block
                         (a2c_web_search_result_plain_text content)
                         None
                         (a2c_web_search_result_annotations
                            content)
                   | A2c_web_fetch_result (_, _, content) ->
                       a2c_chat_text_block
                         (a2c_web_fetch_result_plain_text content)
                         None
                         (a2c_web_fetch_result_annotations
                            content)
                   | A2c_code_execution_result
                       (block_type, _, _, content) ->
                       a2c_chat_text_block
                         (a2c_code_execution_result_plain_text
                            block_type content)
                         None
                         (a2c_code_execution_result_annotations
                            content)
                   | A2c_tool_search_result (_, _, content) ->
                       a2c_chat_text_block
                         (a2c_tool_search_result_plain_text content)
                         None
                         (a2c_tool_search_result_annotations
                            content)
                   | A2c_server_tool_use (id, name, _, input) ->
                       a2c_chat_text_block
                         (a2c_server_tool_use_plain_text id name
                            input)
                         None
                         [ a2c_server_tool_use_annotation id name
                             input ])
                 message.a2c_parts)
          else
            Json.String (a2c_content_text message.a2c_parts)
        in
        let entry =
          [ ("role", Json.String message.a2c_role);
            ("content", content) ]
          @
          if message.a2c_tool_calls = [] then []
          else
            [ ( "tool_calls",
                Json.Array
                  (List.map
                     (fun call ->
                       Json.Object
                         [ ("id", Json.String call.a2c_id);
                           ("type", Json.String "function");
                           ( "function",
                             Json.Object
                               [ ("name", Json.String call.a2c_name);
                                 ( "arguments",
                                   Json.String
                                     (a2c_normalized_arguments
                                        call.a2c_arguments) ) ] )
                         ])
                     message.a2c_tool_calls) ) ]
        in
        messages := Json.Object entry :: !messages
      end)
    req.xp_messages;
  let fields =
    [ ("model", Json.String req.xp_model);
      ("messages", Json.Array (List.rev !messages));
      ("stream", Json.Bool req.xp_stream) ]
  in
  let fields =
    if req.xp_stream then
      fields
      @ [ ( "stream_options",
            Json.Object [ ("include_usage", Json.Bool true) ] ) ]
    else fields
  in
  let fields =
    match a2c_sanitize_effort req.xp_model req.xp_effort with
    | Some effort ->
        fields @ [ ("reasoning_effort", Json.String effort) ]
    | None -> fields
  in
  let fields =
    match req.xp_max_tokens with
    | Some value -> fields @ [ ("max_tokens", value) ]
    | None -> fields
  in
  let fields =
    match req.xp_temperature with
    | Some value -> fields @ [ ("temperature", value) ]
    | None -> fields
  in
  let fields =
    match req.xp_top_p with
    | Some value -> fields @ [ ("top_p", value) ]
    | None -> fields
  in
  let tools = xp_unique_tools req.xp_tools in
  let fields =
    if tools = [] then fields
    else
      fields
      @ [ ( "tools",
            Json.Array
              (List.map
                 (fun (name, description, schema) ->
                   Json.Object
                     [ ("type", Json.String "function");
                       ( "function",
                         Json.Object
                           [ ("name", Json.String name);
                             ( "description",
                               Json.String description );
                             ("parameters", schema) ] ) ])
                 tools) ) ]
  in
  let fields =
    match a2c_chat_tool_choice req.xp_tool_choice with
    | Some choice when tools <> [] ->
        fields @ [ ("tool_choice", choice) ]
    | _ -> fields
  in
  Json.Object fields

let xp_responses_file_block url filename =
  let name = a2c_document_filename url filename in
  if
    String.length url > 7
    && (String.sub url 0 7 = "http://"
       || String.sub url 0 8 = "https://")
  then
    Json.Object
      [ ("type", Json.String "input_file");
        ("filename", Json.String name);
        ("file_url", Json.String url) ]
  else
    Json.Object
      [ ("type", Json.String "input_file");
        ("filename", Json.String name);
        ("file_data", Json.String url) ]

let xp_emit_responses req =
  let req =
    { req with
      xp_messages =
        a2c_expand_server_tool_uses
          (a2c_expand_tool_search_results
             (a2c_expand_code_execution_results
                (a2c_expand_web_fetch_results
                   (a2c_expand_web_search_results
                      (a2c_expand_search_results
                         (a2c_expand_document_context
                            req.xp_messages)))))) }
  in
  let input = ref [] in
  List.iter
    (fun message ->
      if message.a2c_role = "tool" then begin
        let images =
          List.filter_map
            (function
              | A2c_image (url, _) ->
                  Some
                    (Json.Object
                       [ ("type", Json.String "input_image");
                         ("image_url", Json.String url);
                         ("detail", Json.String "high") ])
              | A2c_audio (url, _) ->
                  Some (a2c_input_audio_block url)
              | A2c_video (url, _) ->
                  Some
                    (Json.Object
                       [ ("type", Json.String "input_text");
                         ( "text",
                           Json.String
                             (a2c_video_placeholder url) ) ])
              | A2c_document (url, filename, _, _, _) ->
                  Some (xp_responses_file_block url filename)
              | A2c_text _ | A2c_refusal _ | A2c_search_result _
              | A2c_web_search_result _ | A2c_web_fetch_result _
              | A2c_code_execution_result _
              | A2c_tool_search_result _
              | A2c_server_tool_use _ -> None)
            message.a2c_parts
        in
        let annotated =
          List.exists
            (function
              | A2c_text (_, _, annotations) ->
                  annotations <> []
              | A2c_search_result (_, _, _, nested) ->
                  a2c_search_result_citations nested <> []
              | A2c_web_search_result (_, _, content) ->
                  a2c_web_search_result_annotations content <> []
              | A2c_web_fetch_result (_, _, content) ->
                  a2c_web_fetch_result_annotations content <> []
              | A2c_code_execution_result (_, _, _, content) ->
                  a2c_code_execution_result_annotations content
                  <> []
              | A2c_tool_search_result (_, _, content) ->
                  a2c_tool_search_result_annotations content <> []
              | A2c_server_tool_use _ -> true
              | _ -> false)
            message.a2c_parts
        in
        let output =
          if annotated then
            Json.Array
              (List.concat_map
                 (function
                   | A2c_text (text, _, annotations) ->
                       [ Json.Object
                           ([ ("type", Json.String "input_text");
                              ("text", Json.String text) ]
                           @
                           match annotations with
                           | [] -> []
                           | _ ->
                               [ ( "annotations",
                                   Json.Array annotations ) ]) ]
                   | A2c_refusal (text, _) ->
                       [ Json.Object
                           [ ("type", Json.String "input_text");
                             ("text", Json.String text) ] ]
                   | A2c_search_result (source, title, _, nested) ->
                       a2c_search_result_responses_blocks
                         "input_text" source title nested
                   | A2c_web_search_result (_, _, content) ->
                       a2c_web_search_result_responses_blocks
                         "input_text" content
                   | A2c_web_fetch_result (_, _, content) ->
                       a2c_web_fetch_result_responses_blocks
                         "input_text" content
                   | A2c_code_execution_result
                       (block_type, _, _, content) ->
                       a2c_code_execution_result_responses_blocks
                         "input_text" block_type content
                   | A2c_tool_search_result (_, _, content) ->
                       a2c_tool_search_result_responses_blocks
                         "input_text" content
                   | A2c_server_tool_use (id, name, _, input) ->
                       a2c_server_tool_use_responses_blocks
                         "input_text" id name input
                   | A2c_image (url, _) ->
                       [ Json.Object
                           [ ("type", Json.String "input_image");
                             ("image_url", Json.String url);
                             ("detail", Json.String "high") ] ]
                   | A2c_audio (url, _) ->
                       [ a2c_input_audio_block url ]
                   | A2c_video (url, _) ->
                       [ Json.Object
                           [ ("type", Json.String "input_text");
                             ( "text",
                               Json.String
                                 (a2c_video_placeholder url) ) ] ]
                   | A2c_document (url, filename, _, _, _) ->
                       [ xp_responses_file_block url filename ])
                 message.a2c_parts)
          else if images = [] then
            Json.String (a2c_content_text message.a2c_parts)
          else
            Json.Array
              (Json.Object
                 [ ("type", Json.String "input_text");
                   ( "text",
                     Json.String
                       (let text =
                          String.trim
                            (a2c_content_text message.a2c_parts)
                        in
                        if text = "" then "[Image attached]"
                        else text) ) ]
               :: images)
        in
        input :=
          Json.Object
            [ ("type", Json.String "function_call_output");
              ( "call_id",
                Json.String
                  (Option.value message.a2c_tool_call_id
                     ~default:"") );
              ("output", output) ]
          :: !input
      end
      else begin
        if message.a2c_parts <> [] then begin
          let text_type =
            if message.a2c_role = "assistant" then "output_text"
            else "input_text"
          in
          input :=
            Json.Object
              [ ("role", Json.String message.a2c_role);
                ( "content",
                  Json.Array
                    (List.map
                       (function
                         | A2c_refusal (text, _)
                           when message.a2c_role = "assistant" ->
                             a2c_refusal_block text
                         | A2c_refusal (text, _) ->
                             Json.Object
                               [ ("type", Json.String text_type);
                                 ("text", Json.String text) ]
                         | A2c_text (text, _, annotations) ->
                             Json.Object
                               ([ ("type", Json.String text_type);
                                  ("text", Json.String text) ]
                               @
                               if
                                 text_type = "output_text"
                                 || annotations <> []
                               then
                                 [ ( "annotations",
                                     Json.Array annotations ) ]
                               else [])
                         | A2c_image (url, _) ->
                             Json.Object
                               [ ( "type",
                                   Json.String "input_image" );
                                 ("image_url", Json.String url) ]
                         | A2c_audio (url, _) ->
                             a2c_input_audio_block url
                         | A2c_video (url, _) ->
                             Json.Object
                               [ ("type", Json.String text_type);
                                 ( "text",
                                   Json.String
                                     (a2c_video_placeholder url) )
                               ]
                         | A2c_document (url, filename, _, _, _) ->
                             xp_responses_file_block url filename
                         | A2c_search_result
                             (source, title, _, nested) ->
                             Json.Object
                               ([ ("type", Json.String text_type);
                                  ( "text",
                                    Json.String
                                      (a2c_search_result_plain_text
                                         source title nested) ) ]
                               @
                               match
                                 a2c_search_result_citations nested
                               with
                               | [] ->
                                   if text_type = "output_text"
                                   then
                                     [ ( "annotations",
                                         Json.Array [] ) ]
                                   else []
                               | annotations ->
                                   [ ( "annotations",
                                       Json.Array annotations ) ])
                         | A2c_web_search_result (_, _, content) ->
                             Json.Object
                               ([ ("type", Json.String text_type);
                                  ( "text",
                                    Json.String
                                      (a2c_web_search_result_plain_text
                                         content) ) ]
                               @
                               match
                                 a2c_web_search_result_annotations
                                   content
                               with
                               | [] ->
                                   if text_type = "output_text"
                                   then
                                     [ ( "annotations",
                                         Json.Array [] ) ]
                                   else []
                               | annotations ->
                                   [ ( "annotations",
                                       Json.Array annotations ) ])
                         | A2c_web_fetch_result (_, _, content) ->
                             Json.Object
                               ([ ("type", Json.String text_type);
                                  ( "text",
                                    Json.String
                                      (a2c_web_fetch_result_plain_text
                                         content) ) ]
                               @
                               match
                                 a2c_web_fetch_result_annotations
                                   content
                               with
                               | [] ->
                                   if text_type = "output_text"
                                   then
                                     [ ( "annotations",
                                         Json.Array [] ) ]
                                   else []
                               | annotations ->
                                   [ ( "annotations",
                                       Json.Array annotations ) ])
                         | A2c_code_execution_result
                             (block_type, _, _, content) ->
                             Json.Object
                               ([ ("type", Json.String text_type);
                                  ( "text",
                                    Json.String
                                      (a2c_code_execution_result_plain_text
                                         block_type content) ) ]
                               @
                               match
                                 a2c_code_execution_result_annotations
                                   content
                               with
                               | [] ->
                                   if text_type = "output_text"
                                   then
                                     [ ( "annotations",
                                         Json.Array [] ) ]
                                   else []
                               | annotations ->
                                   [ ( "annotations",
                                       Json.Array annotations ) ])
                         | A2c_tool_search_result (_, _, content) ->
                             Json.Object
                               ([ ("type", Json.String text_type);
                                  ( "text",
                                    Json.String
                                      (a2c_tool_search_result_plain_text
                                         content) ) ]
                               @
                               match
                                 a2c_tool_search_result_annotations
                                   content
                               with
                               | [] ->
                                   if text_type = "output_text"
                                   then
                                     [ ( "annotations",
                                         Json.Array [] ) ]
                                   else []
                               | annotations ->
                                   [ ( "annotations",
                                       Json.Array annotations ) ])
                         | A2c_server_tool_use (id, name, _, input) ->
                             Json.Object
                               [ ("type", Json.String text_type);
                                 ( "text",
                                   Json.String
                                     (a2c_server_tool_use_plain_text
                                        id name input) );
                                 ( "annotations",
                                   Json.Array
                                     [ a2c_server_tool_use_annotation
                                         id name input ] ) ])
                       message.a2c_parts) ) ]
            :: !input
        end;
        List.iter
          (fun call ->
            input :=
              Json.Object
                [ ("type", Json.String "function_call");
                  ("call_id", Json.String call.a2c_id);
                  ("name", Json.String call.a2c_name);
                  ("arguments", Json.String call.a2c_arguments) ]
              :: !input)
          message.a2c_tool_calls
      end)
    req.xp_messages;
  let fields =
    [ ("model", Json.String req.xp_model);
      ("input", Json.Array (List.rev !input));
      ("stream", Json.Bool req.xp_stream) ]
  in
  let fields =
    match req.xp_instructions with
    | Some text when text <> "" ->
        fields @ [ ("instructions", Json.String text) ]
    | _ -> fields
  in
  let fields =
    match a2c_sanitize_effort req.xp_model req.xp_effort with
    | Some effort ->
        fields
        @ [ ( "reasoning",
              Json.Object [ ("effort", Json.String effort) ] ) ]
    | None -> fields
  in
  let fields =
    match req.xp_max_tokens with
    | Some value -> fields @ [ ("max_output_tokens", value) ]
    | None -> fields
  in
  let fields =
    match req.xp_temperature with
    | Some value -> fields @ [ ("temperature", value) ]
    | None -> fields
  in
  let fields =
    match req.xp_top_p with
    | Some value -> fields @ [ ("top_p", value) ]
    | None -> fields
  in
  let tools = xp_unique_tools req.xp_tools in
  let fields =
    if tools = [] then fields
    else
      fields
      @ [ ( "tools",
            Json.Array
              (List.map
                 (fun (name, description, schema) ->
                   Json.Object
                     [ ("type", Json.String "function");
                       ("name", Json.String name);
                       ("description", Json.String description);
                       ("parameters", schema) ])
                 tools) ) ]
  in
  Json.Object fields

let xp_anthropic_image_block url =
  if String.length url > 5 && String.sub url 0 5 = "data:" then
    match String.index_opt url ',' with
    | Some comma ->
        let meta = String.sub url 5 (comma - 5) in
        let media =
          match String.index_opt meta ';' with
          | Some semi -> String.sub meta 0 semi
          | None -> meta
        in
        Json.Object
          [ ("type", Json.String "image");
            ( "source",
              Json.Object
                [ ("type", Json.String "base64");
                  ("media_type", Json.String media);
                  ( "data",
                    Json.String
                      (String.sub url (comma + 1)
                         (String.length url - comma - 1)) ) ] ) ]
    | None ->
        Json.Object
          [ ("type", Json.String "text");
            ("text", Json.String "[Image attached]") ]
  else
    Json.Object
      [ ("type", Json.String "image");
        ( "source",
          Json.Object
            [ ("type", Json.String "url");
              ("url", Json.String url) ] ) ]

let xp_anthropic_document_block url filename cache context
    citations =
  let title =
    (match filename with
     | Some name when name <> "" ->
         [ ("title", Json.String name) ]
     | _ -> [])
    @ (match context with
       | Some text when text <> "" ->
           [ ("context", Json.String text) ]
       | _ -> [])
    @ (match citations with
       | Some enabled ->
           [ ( "citations",
               Json.Object [ ("enabled", Json.Bool enabled) ] )
           ]
       | None -> [])
    @
    match cache with
    | Some cache -> [ ("cache_control", cache) ]
    | None -> []
  in
  if String.length url > 5 && String.sub url 0 5 = "data:" then
    match String.index_opt url ',' with
    | Some comma ->
        let meta = String.sub url 5 (comma - 5) in
        let media =
          match String.index_opt meta ';' with
          | Some semi -> String.sub meta 0 semi
          | None -> meta
        in
        Json.Object
          ([ ("type", Json.String "document");
             ( "source",
               Json.Object
                 [ ("type", Json.String "base64");
                   ("media_type", Json.String media);
                   ( "data",
                     Json.String
                       (String.sub url (comma + 1)
                          (String.length url - comma - 1)) ) ] )
           ]
          @ title)
    | None ->
        Json.Object
          [ ("type", Json.String "text");
            ("text", Json.String "[Document attached]") ]
  else
    Json.Object
      ([ ("type", Json.String "document");
         ( "source",
           Json.Object
             [ ("type", Json.String "url");
               ("url", Json.String url) ] ) ]
      @ title)

let xp_emit_anthropic req =
  let messages = ref [] in
  List.iter
    (fun message ->
      if message.a2c_role = "tool" then
        (* tool_result content is a block array when the
           result carries images or annotated text (native
           citations restore on their text block, the rest
           stay visible), plain text otherwise *)
        let content =
          let annotated =
            List.exists
              (function
                | A2c_text (_, _, annotations) ->
                    annotations <> []
                | A2c_search_result _ | A2c_web_search_result _
                | A2c_web_fetch_result _
                | A2c_code_execution_result _
                | A2c_tool_search_result _
                | A2c_server_tool_use _ -> true
                | _ -> false)
              message.a2c_parts
          in
          if annotated then
            Json.Array
              (List.map
                 (function
                   | A2c_text (text, _, annotations) ->
                       a2c_anthropic_text_block text
                         annotations
                   | A2c_refusal (text, _) ->
                       Json.Object
                         [ ("type", Json.String "text");
                           ("text", Json.String text) ]
                   | A2c_image (url, _) ->
                       xp_anthropic_image_block url
                   | A2c_audio _ ->
                       Json.Object
                         [ ("type", Json.String "text");
                           ( "text",
                             Json.String "[Audio attached]" ) ]
                   | A2c_video (url, _) ->
                       Json.Object
                         [ ("type", Json.String "text");
                           ( "text",
                             Json.String
                               (a2c_video_placeholder url) ) ]
                   | A2c_document
                       (url, filename, cache, context, citations)
                     ->
                       xp_anthropic_document_block url filename
                         cache context citations
                   | A2c_search_result
                       (source, title, cache, nested) ->
                       a2c_anthropic_search_result_block source
                         title cache nested
                   | A2c_web_search_result
                       (tool_use_id, cache, content) ->
                       a2c_anthropic_web_search_result_block
                         tool_use_id cache content
                   | A2c_web_fetch_result
                       (tool_use_id, cache, content) ->
                       a2c_anthropic_web_fetch_result_block
                         tool_use_id cache content
                   | A2c_code_execution_result
                       (block_type, tool_use_id, cache, content)
                     ->
                       a2c_anthropic_code_execution_result_block
                         block_type tool_use_id cache content
                   | A2c_tool_search_result
                       (tool_use_id, cache, content) ->
                       a2c_anthropic_tool_search_result_block
                         tool_use_id cache content
                   | A2c_server_tool_use (id, name, cache, input) ->
                       a2c_anthropic_server_tool_use_block id name
                         cache input)
                 message.a2c_parts)
          else
            let images =
              List.filter_map
                (function
                  | A2c_image (url, _) ->
                      Some (xp_anthropic_image_block url)
                  | A2c_document
                      (url, filename, cache, context, citations) ->
                      Some
                        (xp_anthropic_document_block url filename
                           cache context citations)
                  | A2c_audio _ | A2c_video _ | A2c_text _
                  | A2c_refusal _ | A2c_search_result _
                  | A2c_web_search_result _
                  | A2c_web_fetch_result _
                  | A2c_code_execution_result _
                  | A2c_tool_search_result _
                  | A2c_server_tool_use _ -> None)
                message.a2c_parts
            in
            if images = [] then
              Json.String (a2c_content_text message.a2c_parts)
            else
              let text = a2c_content_text message.a2c_parts in
              Json.Array
                ((if text = "" then []
                  else
                    [ Json.Object
                        [ ("type", Json.String "text");
                          ("text", Json.String text) ] ])
                @ images)
        in
        messages :=
          Json.Object
            [ ("role", Json.String "user");
              ( "content",
                Json.Array
                  [ Json.Object
                      [ ("type", Json.String "tool_result");
                        ( "tool_use_id",
                          Json.String
                            (Option.value message.a2c_tool_call_id
                               ~default:"") );
                        ("content", content) ] ] ) ]
          :: !messages
      else if message.a2c_role <> "system" then begin
        let blocks =
          List.map
            (function
              | A2c_refusal (text, _) ->
                  Json.Object
                    [ ("type", Json.String "text");
                      ("text", Json.String text) ]
              | A2c_text (text, _, annotations) ->
                  a2c_anthropic_text_block text annotations
              | A2c_image (url, _) ->
                  xp_anthropic_image_block url
              | A2c_audio _ ->
                  Json.Object
                    [ ("type", Json.String "text");
                      ("text", Json.String "[Audio attached]") ]
              | A2c_video (url, _) ->
                  Json.Object
                    [ ("type", Json.String "text");
                      ( "text",
                        Json.String (a2c_video_placeholder url) )
                    ]
              | A2c_document
                  (url, filename, cache, context, citations) ->
                  xp_anthropic_document_block url filename cache
                    context citations
              | A2c_search_result (source, title, cache, nested) ->
                  a2c_anthropic_search_result_block source title
                    cache nested
              | A2c_web_search_result (tool_use_id, cache, content)
                ->
                  a2c_anthropic_web_search_result_block tool_use_id
                    cache content
              | A2c_web_fetch_result (tool_use_id, cache, content)
                ->
                  a2c_anthropic_web_fetch_result_block tool_use_id
                    cache content
              | A2c_code_execution_result
                  (block_type, tool_use_id, cache, content) ->
                  a2c_anthropic_code_execution_result_block
                    block_type tool_use_id cache content
              | A2c_tool_search_result
                  (tool_use_id, cache, content) ->
                  a2c_anthropic_tool_search_result_block
                    tool_use_id cache content
              | A2c_server_tool_use (id, name, cache, input) ->
                  a2c_anthropic_server_tool_use_block id name cache
                    input)
            message.a2c_parts
          @ List.map
              (fun call ->
                Json.Object
                  [ ("type", Json.String "tool_use");
                    ("id", Json.String call.a2c_id);
                    ("name", Json.String call.a2c_name);
                    ( "input",
                      a2c_parse_arguments call.a2c_arguments ) ])
              message.a2c_tool_calls
        in
        if blocks <> [] then
          messages :=
            Json.Object
              [ ("role", Json.String message.a2c_role);
                ("content", Json.Array blocks) ]
            :: !messages
      end)
    req.xp_messages;
  let system_text =
    let from_messages =
      req.xp_messages
      |> List.filter (fun m -> m.a2c_role = "system")
      |> List.map (fun m -> a2c_content_text m.a2c_parts)
      |> List.filter (fun t -> t <> "")
    in
    match req.xp_instructions with
    | Some text when text <> "" -> text :: from_messages
    | _ -> from_messages
  in
  let fields =
    [ ("model", Json.String req.xp_model);
      ("messages", Json.Array (List.rev !messages));
      ( "max_tokens",
        Option.value req.xp_max_tokens ~default:(num_int 4096) );
      ("stream", Json.Bool req.xp_stream) ]
  in
  let fields =
    if system_text = [] then fields
    else
      fields
      @ [ ( "system",
            Json.String (String.concat "\n\n" system_text) ) ]
  in
  let fields =
    match a2c_sanitize_effort req.xp_model req.xp_effort with
    | Some effort ->
        let budget =
          match effort with
          | "minimal" | "low" -> 1024
          | "medium" -> 2048
          | "high" -> 4096
          | _ -> 8192
        in
        fields
        @ [ ( "thinking",
              Json.Object
                [ ("type", Json.String "enabled");
                  ("budget_tokens", num_int budget) ] ) ]
    | None -> fields
  in
  let fields =
    match req.xp_temperature with
    | Some value -> fields @ [ ("temperature", value) ]
    | None -> fields
  in
  let fields =
    match req.xp_top_p with
    | Some value -> fields @ [ ("top_p", value) ]
    | None -> fields
  in
  let tools = xp_unique_tools req.xp_tools in
  let fields =
    if tools = [] then fields
    else
      fields
      @ [ ( "tools",
            Json.Array
              (List.map
                 (fun (name, description, schema) ->
                   Json.Object
                     [ ("name", Json.String name);
                       ("description", Json.String description);
                       ("input_schema", schema) ])
                 tools) ) ]
  in
  Json.Object fields

let xp_gemini_media_part default_mime fallback url =
  if String.length url > 5 && String.sub url 0 5 = "data:" then
    match String.index_opt url ',' with
    | Some comma ->
        let meta = String.sub url 5 (comma - 5) in
        let media =
          match String.index_opt meta ';' with
          | Some semi -> String.sub meta 0 semi
          | None -> meta
        in
        Json.Object
          [ ( "inlineData",
              Json.Object
                [ ("mimeType", Json.String media);
                  ( "data",
                    Json.String
                      (String.sub url (comma + 1)
                         (String.length url - comma - 1)) ) ] ) ]
    | None -> Json.Object [ ("text", Json.String fallback) ]
  else
    Json.Object
      [ ( "fileData",
          Json.Object
            [ ("mimeType", Json.String default_mime);
              ("fileUri", Json.String url) ] ) ]

let xp_gemini_image_part url =
  xp_gemini_media_part "image/*" "[Image attached]" url

let xp_gemini_audio_part url =
  xp_gemini_media_part
    (if contains_sub url ".mp3" then "audio/mp3"
     else "audio/wav")
    "[Audio attached]" url

let xp_gemini_video_part url =
  xp_gemini_media_part
    (if contains_sub url ".mov" then "video/quicktime"
     else if contains_sub url ".webm" then "video/webm"
     else "video/mp4")
    "[Video attached]" url

let xp_gemini_document_part url =
  xp_gemini_media_part "application/pdf" "[Document attached]"
    url

let xp_emit_gemini req =
  let req =
    { req with
      xp_messages = a2c_expand_document_context req.xp_messages }
  in
  let call_names = Hashtbl.create 16 in
  List.iter
    (fun message ->
      List.iter
        (fun call -> Hashtbl.replace call_names call.a2c_id call.a2c_name)
        message.a2c_tool_calls)
    req.xp_messages;
  (* contents items carry their Gemini citation sources
     alongside the parts, restored as citationMetadata on
     the item; an item with citations but no parts still
     emits so the sources are not dropped *)
  let contents = ref [] in
  let add role parts citations =
    if parts <> [] || citations <> [] then
      match !contents with
      | (prev_role, prev_parts, prev_citations) :: rest
        when prev_role = role ->
          contents :=
            (role, prev_parts @ parts, prev_citations @ citations)
            :: rest
      | _ -> contents := (role, parts, citations) :: !contents
  in
  let system_text = ref [] in
  (match req.xp_instructions with
   | Some text when text <> "" -> system_text := [ text ]
   | _ -> ());
  List.iter
    (fun message ->
      if message.a2c_role = "system" then begin
        let text = a2c_content_text message.a2c_parts in
        if text <> "" then system_text := !system_text @ [ text ]
      end
      else if message.a2c_role = "tool" then begin
        let id =
          Option.value message.a2c_tool_call_id ~default:""
        in
        let parts =
          match Hashtbl.find_opt call_names id with
          | Some name ->
              [ Json.Object
                  [ ( "functionResponse",
                      Json.Object
                        [ ("name", Json.String name);
                          ( "response",
                            Json.Object
                              [ ( "output",
                                  Json.String
                                    (a2c_content_text
                                       message.a2c_parts) ) ] )
                        ] ) ] ]
          | None ->
              let text =
                String.trim (a2c_content_text message.a2c_parts)
              in
              if text = "" then []
              else [ Json.Object [ ("text", Json.String text) ] ]
        in
        let images =
          List.filter_map
            (function
              | A2c_image (url, _) ->
                  Some (xp_gemini_image_part url)
              | A2c_audio (url, _) ->
                  Some (xp_gemini_audio_part url)
              | A2c_video (url, _) ->
                  Some (xp_gemini_video_part url)
              | A2c_document (url, _, _, _, _) ->
                  Some (xp_gemini_document_part url)
              | A2c_text _ | A2c_refusal _ | A2c_search_result _
              | A2c_web_search_result _ | A2c_web_fetch_result _
              | A2c_code_execution_result _
              | A2c_tool_search_result _
              | A2c_server_tool_use _ -> None)
            message.a2c_parts
        in
        (* tool-result citations stay visible inside the
           functionResponse output text (a2c_content_text);
           citationMetadata is a model-candidate field *)
        add "user" (parts @ images) []
      end
      else begin
        let role =
          if message.a2c_role = "assistant" then "model" else "user"
        in
        (* Gemini-shaped annotations restore natively as
           citationMetadata on the contents item, the rest
           degrade to visible citation lines in the text *)
        let citations =
          List.concat_map
            (function
              | A2c_text (_, _, annotations) ->
                  fst (a2c_partition_gemini_citations annotations)
              | A2c_search_result (_, _, _, nested) ->
                  fst
                    (a2c_partition_gemini_citations
                       (a2c_search_result_citations nested))
              | _ -> [])
            message.a2c_parts
        in
        let parts =
          List.filter_map
            (function
              | A2c_refusal (text, _) ->
                  if text = "" then None
                  else
                    Some
                      (Json.Object [ ("text", Json.String text) ])
              | A2c_text (text, _, annotations) ->
                  let _, other =
                    a2c_partition_gemini_citations annotations
                  in
                  let text =
                    a2c_text_with_citations text other
                  in
                  if text = "" then None
                  else
                    Some
                      (Json.Object [ ("text", Json.String text) ])
              | A2c_image (url, _) ->
                  Some (xp_gemini_image_part url)
              | A2c_audio (url, _) ->
                  Some (xp_gemini_audio_part url)
              | A2c_video (url, _) ->
                  Some (xp_gemini_video_part url)
              | A2c_document (url, _, _, _, _) ->
                  Some (xp_gemini_document_part url)
              | A2c_search_result (source, title, _, nested) ->
                  let text =
                    a2c_search_result_visible_text
                      (fun citations ->
                        snd
                          (a2c_partition_gemini_citations
                             citations))
                      source title nested
                  in
                  if text = "" then None
                  else
                    Some
                      (Json.Object [ ("text", Json.String text) ])
              | A2c_web_search_result (_, _, content) ->
                  let text =
                    a2c_web_search_result_visible_text content
                  in
                  if text = "" then None
                  else
                    Some
                      (Json.Object [ ("text", Json.String text) ])
              | A2c_web_fetch_result (_, _, content) ->
                  let text =
                    a2c_web_fetch_result_visible_text content
                  in
                  if text = "" then None
                  else
                    Some
                      (Json.Object [ ("text", Json.String text) ])
              | A2c_code_execution_result
                  (block_type, _, _, content) ->
                  let text =
                    a2c_code_execution_result_visible_text
                      block_type content
                  in
                  if text = "" then None
                  else
                    Some
                      (Json.Object [ ("text", Json.String text) ])
              | A2c_tool_search_result (_, _, content) ->
                  let text =
                    a2c_tool_search_result_visible_text content
                  in
                  if text = "" then None
                  else
                    Some
                      (Json.Object [ ("text", Json.String text) ])
              | A2c_server_tool_use (id, name, _, input) ->
                  let text =
                    a2c_server_tool_use_visible_text id name input
                  in
                  Some
                    (Json.Object [ ("text", Json.String text) ]))
            message.a2c_parts
          @ List.map
              (fun call ->
                Json.Object
                  [ ( "functionCall",
                      Json.Object
                        [ ("name", Json.String call.a2c_name);
                          ( "args",
                            a2c_parse_arguments
                              call.a2c_arguments );
                          ("id", Json.String call.a2c_id) ] ) ])
              message.a2c_tool_calls
        in
        add role parts citations
      end)
    req.xp_messages;
  let fields =
    [ ( "contents",
        Json.Array
          (List.rev_map
             (fun (role, parts, citations) ->
               Json.Object
                 ([ ("role", Json.String role);
                    ("parts", Json.Array parts) ]
                 @
                 match citations with
                 | [] -> []
                 | _ ->
                     [ ( "citationMetadata",
                         Json.Object
                           [ ( "citationSources",
                               Json.Array citations ) ] ) ]))
             !contents) ) ]
  in
  let fields =
    if !system_text = [] then fields
    else
      fields
      @ [ ( "systemInstruction",
            Json.Object
              [ ( "parts",
                  Json.Array
                    [ Json.Object
                        [ ( "text",
                            Json.String
                              (String.concat "\n\n" !system_text) )
                        ] ] ) ] ) ]
  in
  let gen = ref [] in
  (match req.xp_max_tokens with
   | Some value -> gen := ("maxOutputTokens", value) :: !gen
   | None -> ());
  (match req.xp_temperature with
   | Some value -> gen := ("temperature", value) :: !gen
   | None -> ());
  (match req.xp_top_p with
   | Some value -> gen := ("topP", value) :: !gen
   | None -> ());
  (match a2c_sanitize_effort req.xp_model req.xp_effort with
   | Some effort ->
       let lower = String.lowercase_ascii req.xp_model in
       if contains_sub lower "gemini-3" then
         gen :=
           ( "thinkingConfig",
             Json.Object
               [ ( "thinkingLevel",
                   Json.String
                     (if effort = "minimal" || effort = "low"
                      then "LOW"
                      else "HIGH") ) ] )
           :: !gen
       else if contains_sub lower "gemini-2.5" then
         gen :=
           ( "thinkingConfig",
             Json.Object
               [ ( "thinkingBudget",
                   num_int
                     (match effort with
                      | "minimal" | "low" -> 1024
                      | "medium" -> 2048
                      | "high" -> 8192
                      | _ -> -1) ) ] )
           :: !gen
   | None -> ());
  let fields =
    if !gen = [] then fields
    else fields @ [ ("generationConfig", Json.Object (List.rev !gen)) ]
  in
  let fields =
    if req.xp_tools = [] then fields
    else
      fields
      @ [ ( "tools",
            Json.Array
              [ Json.Object
                  [ ( "functionDeclarations",
                      Json.Array
                        (List.map
                           (fun (name, description, schema) ->
                             Json.Object
                               [ ("name", Json.String name);
                                 ( "description",
                                   Json.String description );
                                 ("parameters", schema) ])
                           req.xp_tools) ) ] ] );
          ( "toolConfig",
            Json.Object
              [ ( "functionCallingConfig",
                  Json.Object [ ("mode", Json.String "AUTO") ] )
              ] ) ]
  in
  Json.Object fields

let xp_translate_request inbound target body model =
  match xp_parse_request inbound body model with
  | None -> None
  | Some req ->
      let emitted =
        match target with
        | "openai-response" -> xp_emit_responses req
        | "anthropic" -> xp_emit_anthropic req
        | "gemini" -> xp_emit_gemini req
        | _ -> xp_emit_chat req
      in
      Some
        ( Json.to_string emitted,
          List.map (fun (name, _, _) -> name) req.xp_tools,
          req.xp_stream )

(* ---- canonical result parse / emit ---- *)

let xp_result_of_chat record fallback tool_names =
  let choice =
    match get "choices" record with
    | Some (Json.Array (first :: _)) -> first
    | _ -> Json.Null
  in
  let message =
    Option.value (get "message" choice) ~default:Json.Null
  in
  let tool_calls =
    match get "tool_calls" message with
    | Some (Json.Array items) ->
        List.map
          (fun call ->
            let fn =
              Option.value (get "function" call) ~default:Json.Null
            in
            let raw_name =
              match get_string "name" fn with
              | Some name when String.trim name <> "" ->
                  Some (String.trim name)
              | _ -> (
                  match tool_names with
                  | [ only ] -> Some only
                  | _ -> Some "tool")
            in
            { a2c_id =
                (match get_string "id" call with
                 | Some id when String.trim id <> "" ->
                     String.trim id
                 | _ -> a2c_uuid ());
              a2c_name =
                Option.value
                  (a2c_resolve_tool_name tool_names raw_name)
                  ~default:"tool";
              a2c_arguments =
                a2c_normalized_arguments
                  (Option.value (get_string "arguments" fn)
                     ~default:"") })
          items
    | _ -> []
  in
  let usage =
    Option.value (get "usage" record) ~default:Json.Null
  in
  let details =
    Option.value (get "prompt_tokens_details" usage)
      ~default:Json.Null
  in
  { xp_r_model =
      Option.value (get_string "model" record) ~default:fallback;
    xp_r_text = a2c_content_value_text (get "content" message);
    xp_r_annotations =
      a2c_annotations_of message
      @ a2c_annotations_of_parts (get "content" message);
    xp_r_reasoning =
      (match get_string "reasoning_content" message with
       | Some _ as v -> v
       | None -> get_string "reasoning" message);
    xp_r_tool_calls = tool_calls;
    xp_r_input_tokens =
      Option.value
        (xp_number_field [ "prompt_tokens"; "input_tokens" ] usage)
        ~default:(num_int 0);
    xp_r_output_tokens =
      Option.value
        (xp_number_field
           [ "completion_tokens"; "output_tokens" ] usage)
        ~default:(num_int 0);
    xp_r_cached = xp_number_field [ "cached_tokens" ] details;
    xp_r_cache_write =
      xp_number_field [ "cache_write_tokens" ] details;
    xp_r_finish = get_string "finish_reason" choice }

let xp_result_of_responses record fallback tool_names =
  let text = Buffer.create 256 in
  let reasoning = Buffer.create 256 in
  let annotations = ref [] in
  let tool_calls = ref [] in
  (match get "output" record with
   | Some (Json.Array items) ->
       List.iter
         (fun item ->
           match get_string "type" item with
           | Some "message" ->
               annotations :=
                 !annotations
                 @ a2c_annotations_of_parts
                     (get "content" item);
               (match get "content" item with
                | Some (Json.Array parts) ->
                    List.iter
                      (fun part ->
                        if
                          List.mem (get_string "type" part)
                            [ Some "search_result";
                              Some "web_search_tool_result";
                              Some "web_fetch_tool_result";
                              Some "code_execution_tool_result";
                              Some
                                "bash_code_execution_tool_result";
                              Some
                                "text_editor_code_execution_tool_result";
                              Some "tool_search_tool_result";
                              Some "server_tool_use" ]
                        then
                          Buffer.add_string text
                            (a2c_content_value_text
                               (Some (Json.Array [ part ])))
                        else
                          match get_string "text" part with
                          | Some t -> Buffer.add_string text t
                          | None -> ())
                      parts
                | _ -> ())
           | Some
               ( "search_result" | "web_search_tool_result"
               | "web_fetch_tool_result"
               | "code_execution_tool_result"
               | "bash_code_execution_tool_result"
               | "text_editor_code_execution_tool_result"
               | "tool_search_tool_result"
               | "server_tool_use" ) ->
               annotations :=
                 !annotations
                 @ a2c_annotations_of_item item;
               Buffer.add_string text
                 (a2c_content_value_text
                    (Some (Json.Array [ item ])))
           | Some "reasoning" ->
               (match get "summary" item with
                | Some (Json.Array parts) ->
                    List.iter
                      (fun part ->
                        match get_string "text" part with
                        | Some t -> Buffer.add_string reasoning t
                        | None -> ())
                      parts
                | _ -> ())
           | Some ("function_call" | "custom_tool_call") ->
               let raw_name =
                 match get_string "name" item with
                 | Some name when String.trim name <> "" ->
                     Some (String.trim name)
                 | _ -> (
                     match tool_names with
                     | [ only ] -> Some only
                     | _ -> Some "tool")
               in
               tool_calls :=
                 { a2c_id =
                     (match get_string "call_id" item with
                      | Some id when id <> "" -> id
                      | _ ->
                          Option.value (get_string "id" item)
                            ~default:(a2c_uuid ()));
                   a2c_name =
                     Option.value
                       (a2c_resolve_tool_name tool_names raw_name)
                       ~default:"tool";
                   a2c_arguments =
                     (match get_string "arguments" item with
                      | Some args ->
                          a2c_normalized_arguments args
                      | None ->
                          Json.to_string
                            (Json.Object
                               [ ( "input",
                                   Json.String
                                     (Option.value
                                        (get_string "input" item)
                                        ~default:"") ) ])) }
                 :: !tool_calls
           | _ -> ())
         items
   | _ -> ());
  let usage =
    Option.value (get "usage" record) ~default:Json.Null
  in
  let details =
    Option.value (get "input_tokens_details" usage)
      ~default:Json.Null
  in
  let reasoning = Buffer.contents reasoning in
  { xp_r_model =
      Option.value (get_string "model" record) ~default:fallback;
    xp_r_text = Buffer.contents text;
    xp_r_reasoning =
      (if reasoning = "" then None else Some reasoning);
    xp_r_tool_calls = List.rev !tool_calls;
    xp_r_input_tokens =
      Option.value
        (xp_number_field [ "input_tokens" ] usage)
        ~default:(num_int 0);
    xp_r_output_tokens =
      Option.value
        (xp_number_field [ "output_tokens" ] usage)
        ~default:(num_int 0);
    xp_r_cached = xp_number_field [ "cached_tokens" ] details;
    xp_r_cache_write =
      xp_number_field [ "cache_write_tokens" ] details;
    xp_r_finish = get_string "status" record;
    xp_r_annotations = !annotations }

let xp_result_of_anthropic record fallback tool_names =
  let text = Buffer.create 256 in
  let reasoning = Buffer.create 256 in
  let annotations =
    a2c_annotations_of_parts (get "content" record)
  in
  let tool_calls = ref [] in
  (match get "content" record with
   | Some (Json.Array blocks) ->
       List.iter
         (fun block ->
           match get_string "type" block with
           | Some "text" ->
               (match get_string "text" block with
                | Some t -> Buffer.add_string text t
                | None -> ())
           | Some
               ( "search_result" | "web_search_tool_result"
               | "web_fetch_tool_result"
               | "code_execution_tool_result"
               | "bash_code_execution_tool_result"
               | "text_editor_code_execution_tool_result"
               | "tool_search_tool_result"
               | "server_tool_use" ) ->
               Buffer.add_string text
                 (a2c_content_value_text
                    (Some (Json.Array [ block ])))
           | Some "thinking" ->
               (match get_string "thinking" block with
                | Some t -> Buffer.add_string reasoning t
                | None -> ())
           | Some "tool_use" ->
               let raw_name = get_string "name" block in
               tool_calls :=
                 { a2c_id =
                     Option.value (get_string "id" block)
                       ~default:(a2c_uuid ());
                   a2c_name =
                     Option.value
                       (a2c_resolve_tool_name tool_names raw_name)
                       ~default:"tool";
                   a2c_arguments =
                     Json.to_string
                       (match get "input" block with
                        | Some Json.Null | None -> Json.Object []
                        | Some input -> input) }
                 :: !tool_calls
           | _ -> ())
         blocks
   | _ -> ());
  let usage =
    Option.value (get "usage" record) ~default:Json.Null
  in
  let reasoning = Buffer.contents reasoning in
  { xp_r_model =
      Option.value (get_string "model" record) ~default:fallback;
    xp_r_text = Buffer.contents text;
    xp_r_reasoning =
      (if reasoning = "" then None else Some reasoning);
    xp_r_tool_calls = List.rev !tool_calls;
    xp_r_input_tokens =
      Option.value
        (xp_number_field [ "input_tokens" ] usage)
        ~default:(num_int 0);
    xp_r_output_tokens =
      Option.value
        (xp_number_field [ "output_tokens" ] usage)
        ~default:(num_int 0);
    xp_r_cached =
      xp_number_field [ "cache_read_input_tokens" ] usage;
    xp_r_cache_write =
      xp_number_field [ "cache_creation_input_tokens" ] usage;
    xp_r_finish = get_string "stop_reason" record;
    xp_r_annotations = annotations }

let xp_result_of_gemini record fallback _tool_names =
  let candidate =
    match get "candidates" record with
    | Some (Json.Array (first :: _)) -> first
    | _ -> Json.Null
  in
  let text = Buffer.create 256 in
  let reasoning = Buffer.create 256 in
  let tool_calls = ref [] in
  (match get "content" candidate with
   | Some content -> (
       match get "parts" content with
       | Some (Json.Array parts) ->
           List.iter
             (fun part ->
               (match get_string "text" part with
                | Some t ->
                    if get_bool "thought" part = Some true then
                      Buffer.add_string reasoning t
                    else Buffer.add_string text t
                | None -> ());
               match get "functionCall" part with
               | Some call ->
                   tool_calls :=
                     { a2c_id =
                         Option.value (get_string "id" call)
                           ~default:
                             ("call_" ^ secure_random_hex 16);
                       a2c_name =
                         Option.value (get_string "name" call)
                           ~default:"tool";
                       a2c_arguments =
                         Json.to_string
                           (match get "args" call with
                            | Some (Json.Object _ as args) -> args
                            | _ -> Json.Object []) }
                     :: !tool_calls
               | None -> ())
             parts
       | _ -> ())
   | None -> ());
  let usage =
    Option.value (get "usageMetadata" record) ~default:Json.Null
  in
  let reasoning = Buffer.contents reasoning in
  { xp_r_model =
      Option.value (get_string "modelVersion" record)
        ~default:fallback;
    xp_r_text = Buffer.contents text;
    xp_r_reasoning =
      (if reasoning = "" then None else Some reasoning);
    xp_r_tool_calls = List.rev !tool_calls;
    xp_r_input_tokens =
      Option.value
        (xp_number_field [ "promptTokenCount" ] usage)
        ~default:(num_int 0);
    xp_r_output_tokens =
      Option.value
        (xp_number_field
           [ "candidatesTokenCount"; "totalTokenCount" ] usage)
        ~default:(num_int 0);
    xp_r_cached =
      xp_number_field [ "cachedContentTokenCount" ] usage;
    xp_r_cache_write = None;
    xp_r_finish = get_string "finishReason" candidate;
    xp_r_annotations = a2c_gemini_citations_of candidate }

let xp_parse_result target raw fallback tool_names =
  match Json.parse raw with
  | Ok (Json.Object _ as record) ->
      let record =
        if
          get_bool "success" record = Some true
          &&
          match get "data" record with
          | Some (Json.Object _) -> true
          | _ -> false
        then Option.get (get "data" record)
        else record
      in
      Some
        (match target with
         | "openai-response" ->
             xp_result_of_responses record fallback tool_names
         | "anthropic" ->
             xp_result_of_anthropic record fallback tool_names
         | "gemini" ->
             xp_result_of_gemini record fallback tool_names
         | _ -> xp_result_of_chat record fallback tool_names)
  | _ -> None

let xp_stop_reason result =
  if result.xp_r_tool_calls <> [] then "tool_use"
  else if
    List.mem result.xp_r_finish
      [ Some "length"; Some "max_tokens"; Some "incomplete";
        Some "MAX_TOKENS" ]
  then "max_tokens"
  else "end_turn"

let xp_emit_result_anthropic result =
  let content =
    (match result.xp_r_reasoning with
     | Some reasoning when reasoning <> "" ->
         [ Json.Object
             [ ("type", Json.String "thinking");
               ("thinking", Json.String reasoning);
               ("signature", Json.String "relay") ] ]
     | _ -> [])
    @ (if
         result.xp_r_text <> ""
         || result.xp_r_annotations <> []
       then
         [ a2c_anthropic_text_block result.xp_r_text
             result.xp_r_annotations ]
       else [])
    @ List.map
        (fun call ->
          Json.Object
            [ ("type", Json.String "tool_use");
              ("id", Json.String call.a2c_id);
              ("name", Json.String call.a2c_name);
              ( "input",
                a2c_parse_arguments call.a2c_arguments ) ])
        result.xp_r_tool_calls
  in
  Json.Object
    [ ("id", Json.String ("msg_" ^ secure_random_hex 16));
      ("type", Json.String "message");
      ("role", Json.String "assistant");
      ("model", Json.String result.xp_r_model);
      ("content", Json.Array content);
      ("stop_reason", Json.String (xp_stop_reason result));
      ("stop_sequence", Json.Null);
      ( "usage",
        Json.Object
          ([ ("input_tokens", result.xp_r_input_tokens);
             ("output_tokens", result.xp_r_output_tokens) ]
           @ (match result.xp_r_cached with
              | Some v -> [ ("cache_read_input_tokens", v) ]
              | None -> [])
           @
           match result.xp_r_cache_write with
           | Some v -> [ ("cache_creation_input_tokens", v) ]
           | None -> []) ) ]

let xp_emit_result_chat result =
  let finish =
    if result.xp_r_tool_calls <> [] then "tool_calls"
    else if xp_stop_reason result = "max_tokens" then "length"
    else "stop"
  in
  let message =
    [ ("role", Json.String "assistant");
      ( "content",
        if result.xp_r_text = "" && result.xp_r_tool_calls <> []
        then Json.Null
        else Json.String result.xp_r_text ) ]
    @ (match result.xp_r_reasoning with
       | Some reasoning when reasoning <> "" ->
           [ ("reasoning_content", Json.String reasoning) ]
       | _ -> [])
    @ (match result.xp_r_annotations with
       | [] -> []
       | annotations ->
           [ ("annotations", Json.Array annotations) ])
    @
    if result.xp_r_tool_calls = [] then []
    else
      [ ( "tool_calls",
          Json.Array
            (List.map
               (fun call ->
                 Json.Object
                   [ ("id", Json.String call.a2c_id);
                     ("type", Json.String "function");
                     ( "function",
                       Json.Object
                         [ ("name", Json.String call.a2c_name);
                           ( "arguments",
                             Json.String
                               (a2c_normalized_arguments
                                  call.a2c_arguments) ) ] ) ])
               result.xp_r_tool_calls) ) ]
  in
  Json.Object
    [ ("id", Json.String ("chatcmpl-" ^ secure_random_hex 12));
      ("object", Json.String "chat.completion");
      ("model", Json.String result.xp_r_model);
      ( "choices",
        Json.Array
          [ Json.Object
              [ ("index", num_int 0);
                ("message", Json.Object message);
                ("finish_reason", Json.String finish) ] ] );
      ( "usage",
        Json.Object
          [ ("prompt_tokens", result.xp_r_input_tokens);
            ("completion_tokens", result.xp_r_output_tokens);
            ( "prompt_tokens_details",
              Json.Object
                ((match result.xp_r_cached with
                  | Some v -> [ ("cached_tokens", v) ]
                  | None -> [])
                 @
                 match result.xp_r_cache_write with
                 | Some v -> [ ("cache_write_tokens", v) ]
                 | None -> []) ) ] ) ]

let xp_emit_result_responses result =
  let output =
    (match result.xp_r_reasoning with
     | Some reasoning when reasoning <> "" ->
         [ Json.Object
             [ ("type", Json.String "reasoning");
               ("id", Json.String ("rs_" ^ secure_random_hex 12));
               ( "summary",
                 Json.Array
                   [ Json.Object
                       [ ("type", Json.String "summary_text");
                         ("text", Json.String reasoning) ] ] ) ]
         ]
     | _ -> [])
    @ (if
         result.xp_r_text <> ""
         || result.xp_r_annotations <> []
         || result.xp_r_tool_calls = []
       then
         [ Json.Object
             [ ("type", Json.String "message");
               ("id", Json.String ("msg_" ^ secure_random_hex 12));
               ("role", Json.String "assistant");
               ("status", Json.String "completed");
               ( "content",
                 Json.Array
                   [ Json.Object
                       [ ("type", Json.String "output_text");
                         ("text", Json.String result.xp_r_text);
                         ( "annotations",
                           Json.Array result.xp_r_annotations )
                       ] ] ) ]
         ]
       else [])
    @ List.map
        (fun call ->
          Json.Object
            [ ("type", Json.String "function_call");
              ("id", Json.String ("fc_" ^ secure_random_hex 12));
              ("call_id", Json.String call.a2c_id);
              ("name", Json.String call.a2c_name);
              ( "arguments",
                Json.String
                  (a2c_normalized_arguments call.a2c_arguments) );
              ("status", Json.String "completed") ])
        result.xp_r_tool_calls
  in
  Json.Object
    [ ("id", Json.String ("resp_" ^ secure_random_hex 12));
      ("object", Json.String "response");
      ("model", Json.String result.xp_r_model);
      ( "status",
        Json.String
          (if xp_stop_reason result = "max_tokens" then
             "incomplete"
           else "completed") );
      ("output", Json.Array output);
      ( "usage",
        Json.Object
          [ ("input_tokens", result.xp_r_input_tokens);
            ("output_tokens", result.xp_r_output_tokens);
            ( "input_tokens_details",
              Json.Object
                ((match result.xp_r_cached with
                  | Some v -> [ ("cached_tokens", v) ]
                  | None -> [])
                 @
                 match result.xp_r_cache_write with
                 | Some v -> [ ("cache_write_tokens", v) ]
                 | None -> []) ) ] ) ]

let xp_translate_response target inbound raw fallback tool_names =
  match xp_parse_result target raw fallback tool_names with
  | None -> None
  | Some result ->
      Some
        (Json.to_string
           (match inbound with
            | "anthropic" -> xp_emit_result_anthropic result
            | "openai-response" -> xp_emit_result_responses result
            | _ -> xp_emit_result_chat result))

(* ---- streaming: upstream chunk -> canonical events ->
   inbound SSE. Anthropic inbound reuses the a2c stream
   state by feeding it synthetic chat chunks. ---- *)

type xp_event =
  | Xp_text of string
  | Xp_annotations of Json.t list
  | Xp_reasoning of string
  | Xp_tool of int * string option * string option * string
  | Xp_meta of xp_result
  | Xp_error of string

(* a completed streamed server_tool_use block (start
   id/name/input plus accumulated input_json_delta
   fragments; a non-empty fragment stream is the real
   input, the start input is usually {}): plain line
   text plus the whole block verbatim as an annotation,
   never a client tool call *)
let xp_server_tool_events (_index, id, name, start_input, partial)
    =
  let input =
    if partial = "" then start_input
    else
      match Json.parse partial with
      | Ok input -> Some input
      | Error _ -> Some (Json.String partial)
  in
  [ Xp_text (a2c_server_tool_use_plain_text id name input);
    Xp_annotations
      [ a2c_server_tool_use_annotation id name input ] ]

let xp_events_of_chunk target record tool_names next_tool
    server_tools =
  if a2c_truthy (get "error" record) then
    [ Xp_error (a2c_upstream_error_message record) ]
  else
    match target with
    | "openai-response" -> (
        match get_string "type" record with
        | Some "response.output_text.delta" ->
            [ Xp_text
                (Option.value (get_string "delta" record)
                   ~default:"") ]
        | Some "response.reasoning_summary_text.delta" ->
            [ Xp_reasoning
                (Option.value (get_string "delta" record)
                   ~default:"") ]
        | Some "response.output_text.annotation.added" -> (
            match get "annotation" record with
            | Some annotation -> [ Xp_annotations [ annotation ] ]
            | None -> [])
        | Some "response.function_call_arguments.delta" ->
            let index =
              int_of_float
                (Option.value
                   (a2c_field_number "output_index" record)
                   ~default:0.0)
            in
            [ Xp_tool
                ( index,
                  (* item_id is not the call_id; keep the
                     id from output_item.added *)
                  None,
                  None,
                  Option.value (get_string "delta" record)
                    ~default:"" ) ]
        | Some
            ("response.output_item.added"
            | "response.output_item.done") -> (
            let item =
              Option.value (get "item" record) ~default:Json.Null
            in
            match get_string "type" item with
            | Some
                ( "search_result" | "web_search_tool_result"
                | "web_fetch_tool_result"
                | "code_execution_tool_result"
                | "bash_code_execution_tool_result"
                | "text_editor_code_execution_tool_result"
                | "tool_search_tool_result"
                | "server_tool_use" ) ->
                (match
                   a2c_content_value_text
                     (Some (Json.Array [ item ]))
                 with
                 | "" -> []
                 | text -> [ Xp_text text ])
                @
                (match a2c_annotations_of_item item with
                 | [] -> []
                 | annotations -> [ Xp_annotations annotations ])
            | Some "message" ->
                let parts =
                  match get "content" item with
                  | Some (Json.Array parts) ->
                      List.filter
                        (fun part ->
                          List.mem (get_string "type" part)
                            [ Some "search_result";
                              Some "web_search_tool_result";
                              Some "web_fetch_tool_result";
                              Some "code_execution_tool_result";
                              Some
                                "bash_code_execution_tool_result";
                              Some
                                "text_editor_code_execution_tool_result";
                              Some "tool_search_tool_result";
                              Some "server_tool_use" ])
                        parts
                  | _ -> []
                in
                (match
                   a2c_content_value_text (Some (Json.Array parts))
                 with
                 | "" -> []
                 | text -> [ Xp_text text ])
                @
                (match
                   a2c_annotations_of_parts
                     (Some (Json.Array parts))
                 with
                 | [] -> []
                 | annotations -> [ Xp_annotations annotations ])
            | Some ("function_call" | "custom_tool_call") ->
                let index =
                  int_of_float
                    (Option.value
                       (a2c_field_number "output_index" record)
                       ~default:0.0)
                in
                let raw_name = get_string "name" item in
                [ Xp_tool
                    ( index,
                      (match get_string "call_id" item with
                       | Some _ as v -> v
                       | None -> get_string "id" item),
                      a2c_resolve_tool_name tool_names raw_name,
                      "" ) ]
            | _ -> [])
        | Some ("response.completed" | "response.incomplete") ->
            let response =
              Option.value (get "response" record)
                ~default:Json.Null
            in
            [ Xp_meta
                (xp_result_of_responses response "" tool_names) ]
        | Some "response.failed" ->
            let response =
              Option.value (get "response" record)
                ~default:Json.Null
            in
            [ Xp_error (a2c_upstream_error_message response) ]
        | _ -> [])
    | "anthropic" -> (
        match get_string "type" record with
        | Some "content_block_start" -> (
            let block =
              Option.value (get "content_block" record)
                ~default:Json.Null
            in
            match get_string "type" block with
            | Some "tool_use" ->
                let index =
                  int_of_float
                    (Option.value
                       (a2c_field_number "index" record)
                       ~default:0.0)
                in
                [ Xp_tool
                    ( index,
                      get_string "id" block,
                      a2c_resolve_tool_name tool_names
                        (get_string "name" block),
                      "" ) ]
            | Some "text" -> (
                (* a start block may already carry citations;
                   later ones arrive as citations_delta *)
                match a2c_annotations_of block with
                | [] -> []
                | annotations -> [ Xp_annotations annotations ])
            | Some
                ( "search_result" | "web_search_tool_result"
                | "web_fetch_tool_result"
                | "code_execution_tool_result"
                | "bash_code_execution_tool_result"
                | "text_editor_code_execution_tool_result"
                | "tool_search_tool_result" ) ->
                (match
                   a2c_content_value_text
                     (Some (Json.Array [ block ]))
                 with
                 | "" -> []
                 | text -> [ Xp_text text ])
                @
                (match a2c_annotations_of_item block with
                 | [] -> []
                 | annotations -> [ Xp_annotations annotations ])
            | Some "server_tool_use" ->
                (* input arrives as input_json_delta
                   fragments; hold the block until
                   content_block_stop (or stream finish)
                   instead of emitting an empty input or a
                   bogus client tool call *)
                let index =
                  int_of_float
                    (Option.value
                       (a2c_field_number "index" record)
                       ~default:0.0)
                in
                server_tools :=
                  ( index,
                    get_string "id" block,
                    get_string "name" block,
                    get "input" block,
                    "" )
                  :: List.filter
                       (fun (i, _, _, _, _) -> i <> index)
                       !server_tools;
                []
            | _ -> [])
        | Some "content_block_delta" -> (
            let delta =
              Option.value (get "delta" record) ~default:Json.Null
            in
            match get_string "type" delta with
            | Some "text_delta" ->
                [ Xp_text
                    (Option.value (get_string "text" delta)
                       ~default:"") ]
            | Some "thinking_delta" ->
                [ Xp_reasoning
                    (Option.value (get_string "thinking" delta)
                       ~default:"") ]
            | Some "citations_delta" -> (
                match get "citation" delta with
                | Some citation -> [ Xp_annotations [ citation ] ]
                | None -> [])
            | Some "input_json_delta" ->
                let index =
                  int_of_float
                    (Option.value
                       (a2c_field_number "index" record)
                       ~default:0.0)
                in
                let partial =
                  Option.value
                    (get_string "partial_json" delta)
                    ~default:""
                in
                if
                  List.exists
                    (fun (i, _, _, _, _) -> i = index)
                    !server_tools
                then begin
                  server_tools :=
                    List.map
                      (fun ((i, id, name, input, acc) as entry) ->
                        if i = index then
                          (i, id, name, input, acc ^ partial)
                        else entry)
                      !server_tools;
                  []
                end
                else
                  [ Xp_tool (index, None, None, partial) ]
            | _ -> [])
        | Some "content_block_stop" ->
            let index =
              int_of_float
                (Option.value
                   (a2c_field_number "index" record)
                   ~default:0.0)
            in
            (match
               List.find_opt
                 (fun (i, _, _, _, _) -> i = index)
                 !server_tools
             with
             | Some entry ->
                 server_tools :=
                   List.filter
                     (fun (i, _, _, _, _) -> i <> index)
                     !server_tools;
                 xp_server_tool_events entry
             | None -> [])
        | Some "message_delta" ->
            let delta =
              Option.value (get "delta" record) ~default:Json.Null
            in
            let usage =
              Option.value (get "usage" record) ~default:Json.Null
            in
            [ Xp_meta
                { xp_r_model = ""; xp_r_text = "";
                  xp_r_annotations = [];
                  xp_r_reasoning = None; xp_r_tool_calls = [];
                  xp_r_input_tokens =
                    Option.value
                      (xp_number_field [ "input_tokens" ] usage)
                      ~default:(num_int 0);
                  xp_r_output_tokens =
                    Option.value
                      (xp_number_field [ "output_tokens" ] usage)
                      ~default:(num_int 0);
                  xp_r_cached =
                    xp_number_field
                      [ "cache_read_input_tokens" ] usage;
                  xp_r_cache_write =
                    xp_number_field
                      [ "cache_creation_input_tokens" ] usage;
                  xp_r_finish = get_string "stop_reason" delta } ]
        | Some "error" ->
            [ Xp_error (a2c_upstream_error_message record) ]
        | _ -> [])
    | "gemini" ->
        let candidate =
          match get "candidates" record with
          | Some (Json.Array (first :: _)) -> first
          | _ -> Json.Null
        in
        let events = ref [] in
        (match get "content" candidate with
         | Some content -> (
             match get "parts" content with
             | Some (Json.Array parts) ->
                 List.iter
                   (fun part ->
                     (match get_string "text" part with
                      | Some text when text <> "" ->
                          events :=
                            (if get_bool "thought" part = Some true
                             then Xp_reasoning text
                             else Xp_text text)
                            :: !events
                      | _ -> ());
                     match get "functionCall" part with
                     | Some call ->
                         let index = !next_tool in
                         incr next_tool;
                         events :=
                           Xp_tool
                             ( index,
                               (match get_string "id" call with
                                | Some _ as v -> v
                                | None ->
                                    Some
                                      ("call_"
                                      ^ secure_random_hex 16)),
                               a2c_resolve_tool_name tool_names
                                 (get_string "name" call),
                               Json.to_string
                                 (match get "args" call with
                                  | Some (Json.Object _ as args) ->
                                      args
                                  | _ -> Json.Object []) )
                           :: !events
                     | None -> ())
                   parts
             | _ -> ())
         | None -> ());
        (* candidate citationMetadata rides as annotations,
           after the chunk text; Gemini repeats it
           cumulatively across chunks, so xp_stream_dispatch
           drops sources already emitted *)
        (match a2c_gemini_citations_of candidate with
         | [] -> ()
         | citations ->
             events := Xp_annotations citations :: !events);
        let usage =
          Option.value (get "usageMetadata" record)
            ~default:Json.Null
        in
        if
          get_string "modelVersion" record <> None
          || fields_of usage <> []
          || get_string "finishReason" candidate <> None
        then
          events :=
            Xp_meta
              { xp_r_model =
                  Option.value
                    (get_string "modelVersion" record)
                    ~default:"";
                xp_r_text = ""; xp_r_annotations = [];
                xp_r_reasoning = None;
                xp_r_tool_calls = [];
                xp_r_input_tokens =
                  Option.value
                    (xp_number_field [ "promptTokenCount" ] usage)
                    ~default:(num_int 0);
                xp_r_output_tokens =
                  Option.value
                    (xp_number_field [ "candidatesTokenCount" ]
                       usage)
                    ~default:(num_int 0);
                xp_r_cached =
                  xp_number_field [ "cachedContentTokenCount" ]
                    usage;
                xp_r_cache_write = None;
                xp_r_finish =
                  get_string "finishReason" candidate }
            :: !events;
        List.rev !events
    | _ ->
        (* chat chunk *)
        let choice =
          match get "choices" record with
          | Some (Json.Array (first :: _)) -> first
          | _ -> Json.Null
        in
        let delta =
          Option.value (get "delta" choice) ~default:Json.Null
        in
        let events = ref [] in
        let reasoning =
          match get_string "reasoning_content" delta with
          | Some _ as v -> v
          | None -> get_string "reasoning" delta
        in
        (match reasoning with
         | Some text when text <> "" ->
             events := Xp_reasoning text :: !events
         | _ -> ());
        let text = a2c_content_value_text (get "content" delta) in
        if text <> "" then events := Xp_text text :: !events;
        let annotations =
          a2c_annotations_of delta
          @ a2c_annotations_of_parts (get "content" delta)
        in
        if annotations <> [] then
          events := Xp_annotations annotations :: !events;
        (match get "tool_calls" delta with
         | Some (Json.Array calls) ->
             List.iter
               (fun call ->
                 let fn =
                   Option.value (get "function" call)
                     ~default:Json.Null
                 in
                 let index =
                   int_of_float
                     (Option.value
                        (a2c_field_number "index" call)
                        ~default:0.0)
                 in
                 events :=
                   Xp_tool
                     ( index, get_string "id" call,
                       a2c_resolve_tool_name tool_names
                         (get_string "name" fn),
                       Option.value
                         (get_string "arguments" fn)
                         ~default:"" )
                   :: !events)
               calls
         | _ -> ());
        let usage =
          Option.value (get "usage" record) ~default:Json.Null
        in
        if
          fields_of usage <> []
          || get_string "finish_reason" choice <> None
        then begin
          let result =
            xp_result_of_chat record "" tool_names
          in
          events :=
            Xp_meta
              { result with
                xp_r_finish = get_string "finish_reason" choice }
            :: !events
        end;
        List.rev !events

type xp_stream = {
  xp_inbound : string;
  xp_target : string;
  xp_model : string;
  xp_tool_names : string list;
  xp_a2c : a2c_stream option;
  mutable xp_frame : string list;
  mutable xp_next_tool : int;
  mutable xp_failed : bool;
  mutable xp_text_acc : string;
  mutable xp_annotations_acc : Json.t list;
  mutable xp_reasoning_acc : string;
  mutable xp_tools_acc :
    (int * string option * string option * string) list;
  mutable xp_server_tools_acc :
    (int * string option * string option * Json.t option
    * string)
    list;
  mutable xp_meta : xp_result option;
  mutable xp_resp_started : bool;
}

let xp_sse data = "data: " ^ data ^ "\n\n"

let xp_stream_create inbound target model tool_names =
  let a2c, start =
    if inbound = "anthropic" then
      let state, start = a2c_stream_create model tool_names in
      (Some state, start)
    else (None, "")
  in
  let state =
    { xp_inbound = inbound; xp_target = target;
      xp_model = model; xp_tool_names = tool_names;
      xp_a2c = a2c; xp_frame = []; xp_next_tool = 0;
      xp_failed = false; xp_text_acc = "";
      xp_annotations_acc = [];
      xp_reasoning_acc = ""; xp_tools_acc = [];
      xp_server_tools_acc = [];
      xp_meta = None; xp_resp_started = false }
  in
  let start =
    if inbound = "openai-response" then begin
      state.xp_resp_started <- true;
      xp_sse
        (Json.to_string
           (Json.Object
              [ ("type", Json.String "response.created");
                ( "response",
                  Json.Object
                    [ ( "id",
                        Json.String
                          ("resp_" ^ secure_random_hex 12) );
                      ("object", Json.String "response");
                      ("model", Json.String model);
                      ("status", Json.String "in_progress");
                      ("output", Json.Array []) ] ) ]))
    end
    else start
  in
  (state, start)

let xp_tool_acc_update state index id name arguments =
  let existing =
    List.find_opt (fun (i, _, _, _) -> i = index) state.xp_tools_acc
  in
  let _, old_id, old_name, old_args =
    Option.value existing ~default:(index, None, None, "")
  in
  let entry =
    ( index,
      (match id with Some _ as v -> v | None -> old_id),
      (match name with Some _ as v -> v | None -> old_name),
      old_args ^ arguments )
  in
  state.xp_tools_acc <-
    (match existing with
     | Some _ ->
         List.map
           (fun ((i, _, _, _) as item) ->
             if i = index then entry else item)
           state.xp_tools_acc
     | None -> state.xp_tools_acc @ [ entry ])

let xp_emit_event state event =
  (match event with
   | Xp_annotations annotations ->
       state.xp_annotations_acc <-
         state.xp_annotations_acc @ annotations
   | _ -> ());
  match state.xp_inbound with
  | "anthropic" -> (
      (* feed synthetic chat chunk into the a2c translator *)
      match state.xp_a2c with
      | None -> ""
      | Some a2c -> (
          match event with
          | Xp_text text ->
              a2c_stream_dispatch a2c
                (Json.to_string
                   (Json.Object
                      [ ( "choices",
                          Json.Array
                            [ Json.Object
                                [ ( "delta",
                                    Json.Object
                                      [ ( "content",
                                          Json.String text ) ] );
                                  ("finish_reason", Json.Null) ]
                            ] ) ]))
          | Xp_annotations annotations ->
              a2c_stream_dispatch a2c
                (Json.to_string
                   (Json.Object
                      [ ( "choices",
                          Json.Array
                            [ Json.Object
                                [ ( "delta",
                                    Json.Object
                                      [ ( "annotations",
                                          Json.Array annotations )
                                      ] );
                                  ("finish_reason", Json.Null) ]
                            ] ) ]))
          | Xp_reasoning text ->
              a2c_stream_dispatch a2c
                (Json.to_string
                   (Json.Object
                      [ ( "choices",
                          Json.Array
                            [ Json.Object
                                [ ( "delta",
                                    Json.Object
                                      [ ( "reasoning_content",
                                          Json.String text ) ] );
                                  ("finish_reason", Json.Null) ]
                            ] ) ]))
          | Xp_tool (index, id, name, arguments) ->
              a2c_stream_dispatch a2c
                (Json.to_string
                   (Json.Object
                      [ ( "choices",
                          Json.Array
                            [ Json.Object
                                [ ( "delta",
                                    Json.Object
                                      [ ( "tool_calls",
                                          Json.Array
                                            [ Json.Object
                                                ([ ( "index",
                                                     num_int index )
                                                 ]
                                                 @ (match id with
                                                    | Some id ->
                                                        [ ( "id",
                                                            Json.String
                                                              id ) ]
                                                    | None -> [])
                                                 @ [ ( "function",
                                                       Json.Object
                                                         ((match name
                                                           with
                                                           | Some
                                                               name ->
                                                               [ ( "name",
                                                                   Json
                                                                   .String
                                                                     name
                                                                 ) ]
                                                           | None ->
                                                               [])
                                                          @ [ ( "arguments",
                                                                Json
                                                                .String
                                                                  arguments
                                                              ) ]) )
                                                   ]) ] ) ] );
                                  ("finish_reason", Json.Null) ]
                            ] ) ]))
          | Xp_meta meta ->
              a2c_stream_dispatch a2c
                (Json.to_string
                   (Json.Object
                      [ ("choices", Json.Array []);
                        ( "usage",
                          Json.Object
                            [ ( "prompt_tokens",
                                meta.xp_r_input_tokens );
                              ( "completion_tokens",
                                meta.xp_r_output_tokens );
                              ( "prompt_tokens_details",
                                Json.Object
                                  ((match meta.xp_r_cached with
                                    | Some v ->
                                        [ ("cached_tokens", v) ]
                                    | None -> [])
                                   @
                                   match meta.xp_r_cache_write with
                                   | Some v ->
                                       [ ("cache_write_tokens", v) ]
                                   | None -> []) ) ] ) ]))
          | Xp_error message ->
              state.xp_failed <- true;
              a2c_stream_dispatch a2c
                (Json.to_string
                   (Json.Object
                      [ ( "error",
                          Json.Object
                            [ ("message", Json.String message) ]
                        ) ]))))
  | "openai-response" -> (
      match event with
      | Xp_text text ->
          state.xp_text_acc <- state.xp_text_acc ^ text;
          xp_sse
            (Json.to_string
               (Json.Object
                  [ ( "type",
                      Json.String "response.output_text.delta" );
                    ("delta", Json.String text) ]))
      | Xp_annotations annotations ->
          let base =
            List.length state.xp_annotations_acc
            - List.length annotations
          in
          String.concat ""
            (List.mapi
               (fun offset annotation ->
                 xp_sse
                   (Json.to_string
                      (Json.Object
                         [ ( "type",
                             Json.String
                               "response.output_text.annotation.added"
                           );
                           ( "annotation_index",
                             num_int (base + offset) );
                           ("content_index", num_int 0);
                           ("output_index", num_int 0);
                           ("annotation", annotation) ])))
               annotations)
      | Xp_reasoning text ->
          state.xp_reasoning_acc <-
            state.xp_reasoning_acc ^ text;
          xp_sse
            (Json.to_string
               (Json.Object
                  [ ( "type",
                      Json.String
                        "response.reasoning_summary_text.delta" );
                    ("delta", Json.String text) ]))
      | Xp_tool (index, id, name, arguments) ->
          xp_tool_acc_update state index id name arguments;
          if arguments = "" then ""
          else
            xp_sse
              (Json.to_string
                 (Json.Object
                    [ ( "type",
                        Json.String
                          "response.function_call_arguments.delta" );
                      ("output_index", num_int index);
                      ("delta", Json.String arguments) ]))
      | Xp_meta meta ->
          state.xp_meta <- Some meta;
          ""
      | Xp_error message ->
          state.xp_failed <- true;
          xp_sse
            (Json.to_string
               (Json.Object
                  [ ("type", Json.String "response.failed");
                    ( "response",
                      Json.Object
                        [ ("status", Json.String "failed");
                          ( "error",
                            Json.Object
                              [ ( "message",
                                  Json.String message ) ] ) ] )
                  ])))
  | _ -> (
      (* chat inbound *)
      let chunk delta finish usage =
        xp_sse
          (Json.to_string
             (Json.Object
                ([ ("id",
                    Json.String
                      ("chatcmpl-" ^ secure_random_hex 12));
                   ("object", Json.String "chat.completion.chunk");
                   ("model", Json.String state.xp_model);
                   ( "choices",
                     Json.Array
                       [ Json.Object
                           [ ("index", num_int 0);
                             ("delta", delta);
                             ( "finish_reason",
                               match finish with
                               | Some reason -> Json.String reason
                               | None -> Json.Null ) ] ] ) ]
                 @
                 match usage with
                 | Some usage -> [ ("usage", usage) ]
                 | None -> [])))
      in
      match event with
      | Xp_text text ->
          chunk
            (Json.Object [ ("content", Json.String text) ])
            None None
      | Xp_annotations annotations ->
          chunk
            (Json.Object
               [ ("annotations", Json.Array annotations) ])
            None None
      | Xp_reasoning text ->
          chunk
            (Json.Object
               [ ("reasoning_content", Json.String text) ])
            None None
      | Xp_tool (index, id, name, arguments) ->
          xp_tool_acc_update state index id name arguments;
          chunk
            (Json.Object
               [ ( "tool_calls",
                   Json.Array
                     [ Json.Object
                         ([ ("index", num_int index) ]
                          @ (match id with
                             | Some id ->
                                 [ ("id", Json.String id) ]
                             | None -> [])
                          @ [ ("type", Json.String "function");
                              ( "function",
                                Json.Object
                                  ((match name with
                                    | Some name ->
                                        [ ("name", Json.String name) ]
                                    | None -> [])
                                   @ [ ( "arguments",
                                         Json.String arguments ) ])
                              ) ]) ] ) ])
            None None
      | Xp_meta meta ->
          state.xp_meta <- Some meta;
          ""
      | Xp_error message ->
          state.xp_failed <- true;
          xp_sse
            (Json.to_string
               (Json.Object
                  [ ( "error",
                      Json.Object
                        [ ("message", Json.String message) ] ) ])))

let xp_stream_dispatch state data =
  if state.xp_failed || data = "[DONE]" then ""
  else
    match Json.parse data with
    | Ok (Json.Object _ as record) ->
        let record =
          if
            get_bool "success" record = Some true
            &&
            match get "data" record with
            | Some (Json.Object _) -> true
            | _ -> false
          then Option.get (get "data" record)
          else record
        in
        let next_tool = ref state.xp_next_tool in
        let server_tools = ref state.xp_server_tools_acc in
        let events =
          xp_events_of_chunk state.xp_target record
            state.xp_tool_names next_tool server_tools
        in
        state.xp_next_tool <- !next_tool;
        state.xp_server_tools_acc <- !server_tools;
        (* Gemini stream chunks repeat citationMetadata
           cumulatively; a Gemini citation source already
           emitted (or repeated inside one chunk) must not
           ride again as a second annotation / visible
           line. Other annotation shapes are incremental
           deltas and pass through untouched. *)
        let events =
          List.filter_map
            (function
              | Xp_annotations annotations ->
                  let seen = ref state.xp_annotations_acc in
                  let fresh =
                    List.filter
                      (fun annotation ->
                        if
                          a2c_is_gemini_citation annotation
                          && List.mem annotation !seen
                        then false
                        else begin
                          seen := annotation :: !seen;
                          true
                        end)
                      annotations
                  in
                  if fresh = [] then None
                  else Some (Xp_annotations fresh)
              | event -> Some event)
            events
        in
        String.concat ""
          (List.map (xp_emit_event state) events)
    | _ -> ""

let xp_stream_feed_line state line =
  let line =
    let len = String.length line in
    if len > 0 && line.[len - 1] = '\r' then
      String.sub line 0 (len - 1)
    else line
  in
  if line = "" then begin
    match state.xp_frame with
    | [] -> ""
    | data ->
        state.xp_frame <- [];
        xp_stream_dispatch state
          (String.concat "\n" (List.rev data))
  end
  else if
    String.length line >= 5 && String.sub line 0 5 = "data:"
  then begin
    state.xp_frame <-
      String.trim (String.sub line 5 (String.length line - 5))
      :: state.xp_frame;
    ""
  end
  else ""

let xp_stream_flush_frame state =
  match state.xp_frame with
  | [] -> ""
  | data ->
      state.xp_frame <- [];
      xp_stream_dispatch state (String.concat "\n" (List.rev data))

let xp_stream_failed state = state.xp_failed

let xp_stream_finish state =
  let flushed = xp_stream_flush_frame state in
  if state.xp_failed then flushed
  else
    (* a server_tool_use block whose content_block_stop
       never arrived still surfaces, before the finish
       events, instead of vanishing *)
    let pending =
      let entries = List.rev state.xp_server_tools_acc in
      state.xp_server_tools_acc <- [];
      String.concat ""
        (List.concat_map
           (fun entry ->
             List.map (xp_emit_event state)
               (xp_server_tool_events entry))
           entries)
    in
    let flushed = flushed ^ pending in
    match state.xp_inbound with
    | "anthropic" -> (
        match state.xp_a2c with
        | Some a2c -> flushed ^ a2c_stream_finish a2c
        | None -> flushed)
    | "openai-response" ->
        let meta =
          Option.value state.xp_meta
            ~default:
              { xp_r_model = state.xp_model; xp_r_text = "";
                xp_r_annotations = [];
                xp_r_reasoning = None; xp_r_tool_calls = [];
                xp_r_input_tokens = num_int 0;
                xp_r_output_tokens = num_int 0;
                xp_r_cached = None; xp_r_cache_write = None;
                xp_r_finish = None }
        in
        let result =
          { meta with
            xp_r_model =
              (if meta.xp_r_model = "" then state.xp_model
               else meta.xp_r_model);
            xp_r_text = state.xp_text_acc;
            xp_r_annotations =
              (if meta.xp_r_annotations <> [] then
                 meta.xp_r_annotations
               else state.xp_annotations_acc);
            xp_r_reasoning =
              (if state.xp_reasoning_acc = "" then None
               else Some state.xp_reasoning_acc);
            xp_r_tool_calls =
              List.map
                (fun (_, id, name, arguments) ->
                  { a2c_id =
                      Option.value id
                        ~default:("call_" ^ secure_random_hex 12);
                    a2c_name =
                      Option.value name ~default:"tool";
                    a2c_arguments =
                      a2c_normalized_arguments arguments })
                state.xp_tools_acc }
        in
        flushed
        ^ xp_sse
            (Json.to_string
               (Json.Object
                  [ ("type", Json.String "response.completed");
                    ( "response",
                      xp_emit_result_responses result ) ]))
        ^ xp_sse "[DONE]"
    | _ ->
        let meta =
          Option.value state.xp_meta
            ~default:
              { xp_r_model = state.xp_model; xp_r_text = "";
                xp_r_annotations = [];
                xp_r_reasoning = None; xp_r_tool_calls = [];
                xp_r_input_tokens = num_int 0;
                xp_r_output_tokens = num_int 0;
                xp_r_cached = None; xp_r_cache_write = None;
                xp_r_finish = None }
        in
        let finish =
          if state.xp_tools_acc <> [] then "tool_calls"
          else if
            List.mem meta.xp_r_finish
              [ Some "length"; Some "max_tokens";
                Some "incomplete"; Some "MAX_TOKENS" ]
          then "length"
          else "stop"
        in
        flushed
        ^ xp_sse
            (Json.to_string
               (Json.Object
                  [ ( "id",
                      Json.String
                        ("chatcmpl-" ^ secure_random_hex 12) );
                    ( "object",
                      Json.String "chat.completion.chunk" );
                    ("model", Json.String state.xp_model);
                    ( "choices",
                      Json.Array
                        [ Json.Object
                            [ ("index", num_int 0);
                              ("delta", Json.Object []);
                              ( "finish_reason",
                                Json.String finish ) ] ] );
                    ( "usage",
                      Json.Object
                        [ ( "prompt_tokens",
                            meta.xp_r_input_tokens );
                          ( "completion_tokens",
                            meta.xp_r_output_tokens );
                          ( "prompt_tokens_details",
                            Json.Object
                              ((match meta.xp_r_cached with
                                | Some v ->
                                    [ ("cached_tokens", v) ]
                                | None -> [])
                               @
                               match meta.xp_r_cache_write with
                               | Some v ->
                                   [ ("cache_write_tokens", v) ]
                               | None -> []) ) ] ) ]))
        ^ xp_sse "[DONE]"


(* Gemini native carries the model in the path
   (/models/<model>:streamGenerateContent), not the body:
   without extracting it, mapping/catalog/blacklist/usage
   all see an empty model and a mapped model never reaches
   the upstream path. Any model name passes through -- no
   whitelist -- upstream errors surface verbatim. *)
let path_model segments =
  let rec go = function
    | "models" :: segment :: _ -> (
        match String.index_opt segment ':' with
        | Some index -> String.sub segment 0 index
        | None -> segment)
    | _ :: rest -> go rest
    | [] -> ""
  in
  go segments

(* ---- kiro / auggie external adapters ----
   Original cxu (latest main auggieRedirector.ts; kiro
   backend in the freehand line: kiroTuiRelay/kiroServer/
   kiroRoutes/awsEventStream) serves these CLIs through a
   local adapter, not a public config: kiro-cli speaks
   AWS-JSON (x-amz-target) + AWS EventStream to
   KIRO_KAS_ENDPOINT; auggie speaks the Augment API
   (get-models/chat-stream/...) to AUGMENT_API_URL with
   AUGMENT_SESSION_AUTH. Here both adapters live on the
   cxu gateway under /api/relay-gateway/<p>/<g>/kiro and
   .../auggie/<augment-path>, translate to OpenAI chat,
   and re-enter this gateway's chat route over loopback
   so key rotation/quota/mapping/logging apply unchanged.
   The env export sets the CLI token to the gateway token,
   so the external-route auth above covers adapters too. *)

let adapter_starts_with text prefix =
  String.length text >= String.length prefix
  && String.sub text 0 (String.length prefix) = prefix

let crc32_table =
  Array.init 256 (fun n ->
      let c = ref n in
      for _ = 1 to 8 do
        c :=
          if !c land 1 <> 0 then 0xEDB88320 lxor (!c lsr 1)
          else !c lsr 1
      done;
      !c)

let crc32 text =
  let crc = ref 0xFFFFFFFF in
  String.iter
    (fun ch ->
      crc :=
        crc32_table.((!crc lxor Char.code ch) land 0xFF)
        lxor (!crc lsr 8))
    text;
  !crc lxor 0xFFFFFFFF

let be32 n =
  String.init 4 (fun i ->
      Char.chr ((n lsr (24 - (8 * i))) land 0xFF))

(* AWS EventStream frame: prelude + headers + payload + crc *)
let aws_event_frame event_type payload =
  let header name value =
    String.make 1 (Char.chr (String.length name))
    ^ name ^ "\007"
    ^ String.make 2 (Char.chr 0)
    |> fun prefix ->
    let len = String.length value in
    String.sub prefix 0 (String.length prefix - 2)
    ^ String.make 1 (Char.chr ((len lsr 8) land 0xFF))
    ^ String.make 1 (Char.chr (len land 0xFF))
    ^ value
  in
  let headers =
    header ":message-type" "event"
    ^ header ":event-type" event_type
    ^ header ":content-type" "application/json"
  in
  let total = 12 + String.length headers + String.length payload + 4 in
  let prelude = be32 total ^ be32 (String.length headers) in
  let body = prelude ^ be32 (crc32 prelude) ^ headers ^ payload in
  body ^ be32 (crc32 body)

let adapter_uuid () =
  let hex = secure_random_hex 16 in
  Printf.sprintf "%s-%s-4%s-%s-%s"
    (String.sub hex 0 8) (String.sub hex 8 4)
    (String.sub hex 13 3) (String.sub hex 16 4)
    (String.sub hex 20 12)

(* loopback chat call into this gateway; streams SSE deltas
   to callbacks. Returns Ok usage-json or Error message. *)
let adapter_chat_stream ~port ~provider_name ~group_name ~token
    ~request ~on_text ~on_reasoning ~on_tool =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Fun.protect
    ~finally:(fun () -> try Unix.close sock with _ -> ())
    (fun () ->
      Unix.setsockopt_float sock Unix.SO_RCVTIMEO 300.0;
      Unix.connect sock
        (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
      let body = Json.to_string request in
      let path =
        Printf.sprintf "/api/relay-gateway/%s/%s/v1/chat/completions"
          (uri_encode_component provider_name)
          (uri_encode_component group_name)
      in
      send_all sock
        (Printf.sprintf
           "POST %s HTTP/1.1\r\nHost: 127.0.0.1\r\n\
            Authorization: Bearer %s\r\n\
            Content-Type: application/json\r\n\
            Content-Length: %d\r\nConnection: close\r\n\r\n%s"
           path token (String.length body) body);
      (* buffered reader with chunked decoding *)
      let buf = ref "" in
      let fill () =
        let chunk = Bytes.create 16384 in
        match Unix.read sock chunk 0 16384 with
        | 0 -> false
        | n ->
            buf := !buf ^ Bytes.sub_string chunk 0 n;
            true
        | exception Unix.Unix_error (Unix.EINTR, _, _) -> true
      in
      let rec read_until marker =
        match
          let rec find i =
            if i + String.length marker > String.length !buf
            then None
            else if
              String.sub !buf i (String.length marker) = marker
            then Some i
            else find (i + 1)
          in
          find 0
        with
        | Some i ->
            let out = String.sub !buf 0 i in
            buf :=
              String.sub !buf
                (i + String.length marker)
                (String.length !buf - i - String.length marker);
            Some out
        | None -> if fill () then read_until marker else None
      in
      match read_until "\r\n\r\n" with
      | None -> Error "cxu adapter: gateway closed without reply"
      | Some head -> (
          let status =
            try
              Scanf.sscanf head "HTTP/1.1 %d" (fun n -> n)
            with _ -> 0
          in
          let chunked =
            contains_sub (String.lowercase_ascii head) "chunked"
          in
          let usage = ref Json.Null in
          let error_text = Buffer.create 256 in
          let line_buf = ref "" in
          let handle_sse_line line =
            let line = String.trim line in
            if String.length line > 5
               && String.sub line 0 5 = "data:"
            then begin
              let data =
                String.trim
                  (String.sub line 5 (String.length line - 5))
              in
              if data <> "[DONE]" && data <> "" then
                match Json.parse data with
                | Ok json -> (
                    (match get "usage" json with
                     | Some (Json.Object _ as u) -> usage := u
                     | _ -> ());
                    match get "choices" json with
                    | Some (Json.Array (choice :: _)) -> (
                        let delta =
                          match get "delta" choice with
                          | Some d -> d
                          | None ->
                              Option.value (get "message" choice)
                                ~default:Json.Null
                        in
                        (match get_string "content" delta with
                         | Some text when text <> "" ->
                             on_text text
                         | _ -> ());
                        (match
                           get_string "reasoning_content" delta
                         with
                         | Some text when text <> "" ->
                             on_reasoning text
                         | _ -> ());
                        match get "tool_calls" delta with
                        | Some (Json.Array calls) ->
                            List.iter
                              (fun call ->
                                let fn =
                                  Option.value
                                    (get "function" call)
                                    ~default:Json.Null
                                in
                                on_tool
                                  ~index:
                                    (Option.value
                                       (get_int "index" call)
                                       ~default:0)
                                  ~id:
                                    (Option.value
                                       (get_string "id" call)
                                       ~default:"")
                                  ~name:
                                    (Option.value
                                       (get_string "name" fn)
                                       ~default:"")
                                  ~args:
                                    (Option.value
                                       (get_string "arguments" fn)
                                       ~default:""))
                              calls
                        | _ -> ())
                    | _ -> ())
                | Error _ -> ()
            end
          in
          let feed text =
            if status < 200 || status >= 300 then
              Buffer.add_string error_text text
            else begin
              line_buf := !line_buf ^ text;
              let rec drain () =
                match String.index_opt !line_buf '\n' with
                | Some i ->
                    handle_sse_line (String.sub !line_buf 0 i);
                    line_buf :=
                      String.sub !line_buf (i + 1)
                        (String.length !line_buf - i - 1);
                    drain ()
                | None -> ()
              in
              drain ()
            end
          in
          let rec read_exact n =
            if String.length !buf >= n then begin
              let out = String.sub !buf 0 n in
              buf :=
                String.sub !buf n (String.length !buf - n);
              Some out
            end
            else if fill () then read_exact n
            else None
          in
          if chunked then begin
            let rec chunks () =
              match read_until "\r\n" with
              | None -> ()
              | Some size_line -> (
                  let size =
                    int_of_string_opt
                      ("0x"
                      ^ String.trim
                          (match
                             String.index_opt size_line ';'
                           with
                           | Some i ->
                               String.sub size_line 0 i
                           | None -> size_line))
                  in
                  match size with
                  | Some 0 -> ()
                  | Some n -> (
                      match read_exact n with
                      | Some data ->
                          feed data;
                          ignore (read_exact 2);
                          chunks ()
                      | None -> ())
                  | None -> ())
            in
            chunks ()
          end
          else begin
            feed !buf;
            buf := "";
            while fill () do
              feed !buf;
              buf := ""
            done
          end;
          if !line_buf <> "" then handle_sse_line !line_buf;
          if status >= 200 && status < 300 then Ok !usage
          else
            Error
              (Printf.sprintf
                 "cxu adapter: gateway HTTP %d: %s" status
                 (String.trim (Buffer.contents error_text)))))

let adapter_models group =
  sync_models group
  |> List.map (fun model -> fst (split_context_variant model))
  |> dedup_strings

let adapter_default_model group =
  match adapter_models group with
  | model :: _ -> model
  | [] -> ""

let json_array json =
  match json with Some (Json.Array items) -> items | _ -> []

let text_of_json = function
  | Some (Json.String text) -> text
  | _ -> ""

(* ---- kiro ---- *)

let kiro_chat_request body group =
  let conversation =
    Option.value (get "conversationState" body)
      ~default:Json.Null
  in
  let current =
    Option.value
      (get "userInputMessage"
         (Option.value (get "currentMessage" conversation)
            ~default:Json.Null))
      ~default:Json.Null
  in
  let messages = ref [] in
  let push msg = messages := msg :: !messages in
  (match get_string "systemPrompt" body with
   | Some text when text <> "" ->
       push
         (Json.Object
            [ ("role", Json.String "system");
              ("content", Json.String text) ])
   | _ -> ());
  let append_user user =
    let context =
      Option.value (get "userInputMessageContext" user)
        ~default:Json.Null
    in
    List.iter
      (fun result ->
        let id =
          match get_string "toolUseId" result with
          | Some id -> id
          | None ->
              Option.value (get_string "tool_use_id" result)
                ~default:""
        in
        if id <> "" then begin
          let output =
            json_array (get "content" result)
            |> List.map (fun part ->
                   match get_string "text" part with
                   | Some text -> text
                   | None -> (
                       match get "json" part with
                       | Some json -> Json.to_string json
                       | None -> ""))
            |> String.concat "\n"
          in
          push
            (Json.Object
               [ ("role", Json.String "tool");
                 ("tool_call_id", Json.String id);
                 ("content", Json.String output) ])
        end)
      (json_array (get "toolResults" context));
    let content =
      Option.value (get_string "content" user) ~default:""
    in
    let images =
      json_array (get "images" user)
      |> List.filter_map (fun image ->
             let format =
               String.lowercase_ascii
                 (Option.value (get_string "format" image)
                    ~default:"")
             in
             let bytes =
               Option.value
                 (get_string "bytes"
                    (Option.value (get "source" image)
                       ~default:Json.Null))
                 ~default:""
             in
             if
               List.mem format [ "png"; "jpeg"; "gif"; "webp" ]
               && bytes <> ""
             then
               Some
                 (Json.Object
                    [ ("type", Json.String "image_url");
                      ( "image_url",
                        Json.Object
                          [ ( "url",
                              Json.String
                                (Printf.sprintf
                                   "data:image/%s;base64,%s"
                                   format bytes) ) ] ) ])
             else None)
    in
    if images <> [] then
      push
        (Json.Object
           [ ("role", Json.String "user");
             ( "content",
               Json.Array
                 ((if content = "" then []
                   else
                     [ Json.Object
                         [ ("type", Json.String "text");
                           ("text", Json.String content) ] ])
                  @ images) ) ])
    else if content <> "" then
      push
        (Json.Object
           [ ("role", Json.String "user");
             ("content", Json.String content) ])
  in
  List.iter
    (fun entry ->
      match get "userInputMessage" entry with
      | Some user -> append_user user
      | None -> (
          match get "assistantResponseMessage" entry with
          | Some answer ->
              let calls =
                json_array (get "toolUses" answer)
                |> List.filter_map (fun call ->
                       let id =
                         match get_string "toolUseId" call with
                         | Some id -> id
                         | None ->
                             Option.value
                               (get_string "tool_use_id" call)
                               ~default:""
                       in
                       let name =
                         Option.value (get_string "name" call)
                           ~default:""
                       in
                       if id = "" || name = "" then None
                       else
                         Some
                           (Json.Object
                              [ ("id", Json.String id);
                                ("type", Json.String "function");
                                ( "function",
                                  Json.Object
                                    [ ("name", Json.String name);
                                      ( "arguments",
                                        Json.String
                                          (Json.to_string
                                             (Option.value
                                                (get "input" call)
                                                ~default:
                                                  (Json.Object [])))
                                      ) ] ) ]))
              in
              let content =
                Option.value (get_string "content" answer)
                  ~default:""
              in
              if content <> "" || calls <> [] then
                push
                  (Json.Object
                     ([ ("role", Json.String "assistant");
                        ( "content",
                          if content = "" then Json.Null
                          else Json.String content ) ]
                      @
                      if calls = [] then []
                      else [ ("tool_calls", Json.Array calls) ]))
          | None -> ()))
    (json_array (get "history" conversation));
  append_user current;
  let tools =
    let context =
      Option.value (get "userInputMessageContext" current)
        ~default:Json.Null
    in
    json_array (get "tools" context)
    |> List.filter_map (fun tool ->
           (* kiro tool spec may nest under toolSpecification *)
           let spec =
             match get "toolSpecification" tool with
             | Some spec -> spec
             | None -> tool
           in
           match get_string "name" spec with
           | None | Some "" -> None
           | Some name ->
               let schema =
                 match get "inputSchema" spec with
                 | Some schema -> (
                     match get "json" schema with
                     | Some json -> json
                     | None -> schema)
                 | None -> (
                     match get "input_schema" spec with
                     | Some schema -> schema
                     | None ->
                         Json.Object
                           [ ("type", Json.String "object");
                             ("properties", Json.Object []) ])
               in
               Some
                 (Json.Object
                    [ ("type", Json.String "function");
                      ( "function",
                        Json.Object
                          [ ("name", Json.String name);
                            ( "description",
                              Json.String
                                (Option.value
                                   (get_string "description" spec)
                                   ~default:"") );
                            ("parameters", schema) ] ) ]))
  in
  let requested =
    Option.value (get_string "modelId" current) ~default:""
  in
  let models = adapter_models group in
  let model =
    if
      requested = "" || requested = "auto"
      || requested = "simple-task"
    then adapter_default_model group
    else requested
  in
  if model <> "" && models <> [] && not (List.mem model models)
  then
    Error
      "Requested model is not in the selected Kiro relay group"
  else
    Ok
      (Json.Object
         ([ ("model", Json.String model);
            ("messages", Json.Array (List.rev !messages));
            ("stream", Json.Bool true);
            ( "stream_options",
              Json.Object [ ("include_usage", Json.Bool true) ] ) ]
          @
          if tools = [] then []
          else
            [ ("tools", Json.Array tools);
              ("tool_choice", Json.String "auto") ]))

let xp_supported inbound target =
  List.mem inbound [ "openai"; "anthropic"; "openai-response" ]
  && List.mem target
       [ "openai"; "anthropic"; "openai-response"; "gemini";
         "mistral" ]

(* ---- cross-protocol translation (buffered) ----
   Fixed-wire CLIs (agy/grok chat, claude anthropic,
   codex/muse responses) against a group of another
   protocol: original cxu canonicalizes in its gateway.
   Here chat is the canonical form; the upstream call is
   forced non-streaming and a requested stream is
   synthesized from the buffered reply (correct events,
   no incremental tokens). Anthropic->chat keeps its
   existing streaming translator above. Text and tool
   calls convert; provider-specific extras (images,
   thinking signatures, hosted tools) are dropped rather
   than forwarded in a wire format upstream would reject. *)

let xp_obj fields =
  Json.Object
    (List.filter_map
       (fun (name, value) ->
         match value with
         | Some value -> Some (name, value)
         | None -> None)
       fields)

let xp_str value = Some (Json.String value)
let xp_arr values = Some (Json.Array values)

let xp_text_of_content = function
  | Some (Json.String text) -> text
  | Some (Json.Array parts) ->
      parts
      |> List.filter_map (fun part ->
             match get_string "type" part with
             | Some ("text" | "input_text" | "output_text") ->
                 get_string "text" part
             | _ -> None)
      |> String.concat ""
  | _ -> ""

let xp_chat_messages chat =
  match get "messages" chat with
  | Some (Json.Array messages) -> messages
  | _ -> []

let xp_chat_tools chat =
  match get "tools" chat with
  | Some (Json.Array tools) ->
      List.filter_map
        (fun tool ->
          let fn =
            Option.value (get "function" tool) ~default:tool
          in
          match get_string "name" fn with
          | Some name ->
              Some
                ( name,
                  get_string "description" fn,
                  Option.value (get "parameters" fn)
                    ~default:
                      (Json.Object
                         [ ("type", Json.String "object");
                           ( "properties",
                             Json.Object [] ) ]) )
          | None -> None)
        tools
  | _ -> []

let xp_tool_names_of_chat chat =
  List.map (fun (name, _, _) -> name) (xp_chat_tools chat)

(* responses request -> chat request *)
let xp_responses_to_chat record model =
  let messages = ref [] in
  let push message = messages := message :: !messages in
  (match get_string "instructions" record with
   | Some text when text <> "" ->
       push
         (Json.Object
            [ ("role", Json.String "system");
              ("content", Json.String text) ])
   | _ -> ());
  let push_message role content =
    push
      (Json.Object
         [ ("role", Json.String role);
           ("content", Json.String content) ])
  in
  (match get "input" record with
   | Some (Json.String text) -> push_message "user" text
   | Some (Json.Array items) ->
       List.iter
         (fun item ->
           match get_string "type" item with
           | Some "function_call" ->
               push
                 (Json.Object
                    [ ("role", Json.String "assistant");
                      ("content", Json.Null);
                      ( "tool_calls",
                        Json.Array
                          [ Json.Object
                              [ ( "id",
                                  Json.String
                                    (get_string_default
                                       "call_id" "call_0" item) );
                                ( "type",
                                  Json.String "function" );
                                ( "function",
                                  Json.Object
                                    [ ( "name",
                                        Json.String
                                          (get_string_default
                                             "name" "tool" item) );
                                      ( "arguments",
                                        Json.String
                                          (get_string_default
                                             "arguments" "{}"
                                             item) ) ] ) ] ] ) ])
           | Some "function_call_output" ->
               push
                 (Json.Object
                    [ ("role", Json.String "tool");
                      ( "tool_call_id",
                        Json.String
                          (get_string_default "call_id" "call_0"
                             item) );
                      ( "content",
                        Json.String
                          (xp_text_of_content
                             (match get "output" item with
                              | Some (Json.String _ as value) ->
                                  Some value
                              | other -> other)) ) ])
           | _ -> (
               match get_string "role" item with
               | Some role ->
                   push_message role
                     (xp_text_of_content (get "content" item))
               | None -> ()))
         items
   | _ -> ());
  let tools =
    match get "tools" record with
    | Some (Json.Array tools) ->
        List.filter_map
          (fun tool ->
            match get_string "name" tool with
            | Some name ->
                Some
                  (Json.Object
                     [ ("type", Json.String "function");
                       ( "function",
                         xp_obj
                           [ ("name", xp_str name);
                             ( "description",
                               match
                                 get_string "description" tool
                               with
                               | Some text -> xp_str text
                               | None -> None );
                             ( "parameters",
                               Some
                                 (Option.value
                                    (get "parameters" tool)
                                    ~default:
                                      (Json.Object
                                         [ ( "type",
                                             Json.String
                                               "object" );
                                           ( "properties",
                                             Json.Object [] ) ]))
                             ) ] ) ])
            | None -> None)
          tools
    | _ -> []
  in
  xp_obj
    [ ("model", xp_str model);
      ("messages", xp_arr (List.rev !messages));
      ("tools", if tools = [] then None else xp_arr tools);
      ( "tool_choice",
        match get "tool_choice" record with
        | Some (Json.String _ as value) -> Some value
        | Some choice -> (
            match get_string "name" choice with
            | Some name ->
                Some
                  (Json.Object
                     [ ("type", Json.String "function");
                       ( "function",
                         Json.Object
                           [ ("name", Json.String name) ] ) ])
            | None -> None)
        | None -> None );
      ( "max_tokens",
        match get "max_output_tokens" record with
        | Some _ as value -> value
        | None -> get "max_tokens" record );
      ("temperature", get "temperature" record);
      ("top_p", get "top_p" record);
      ("stream", Some (Json.Bool false)) ]

(* chat request -> target request body *)
let xp_chat_to_anthropic chat model =
  let system = ref [] in
  let messages = ref [] in
  let push role blocks =
    messages :=
      Json.Object
        [ ("role", Json.String role);
          ("content", Json.Array blocks) ]
      :: !messages
  in
  let text_block text =
    Json.Object
      [ ("type", Json.String "text");
        ("text", Json.String text) ]
  in
  List.iter
    (fun message ->
      let role = get_string_default "role" "user" message in
      let text = xp_text_of_content (get "content" message) in
      match role with
      | "system" | "developer" ->
          if text <> "" then system := text :: !system
      | "tool" ->
          push "user"
            [ Json.Object
                [ ("type", Json.String "tool_result");
                  ( "tool_use_id",
                    Json.String
                      (get_string_default "tool_call_id" "call_0"
                         message) );
                  ("content", Json.String text) ] ]
      | "assistant" ->
          let blocks =
            (if text = "" then [] else [ text_block text ])
            @ (match get "tool_calls" message with
               | Some (Json.Array calls) ->
                   List.map
                     (fun call ->
                       let fn =
                         Option.value (get "function" call)
                           ~default:Json.Null
                       in
                       Json.Object
                         [ ("type", Json.String "tool_use");
                           ( "id",
                             Json.String
                               (get_string_default "id" "call_0"
                                  call) );
                           ( "name",
                             Json.String
                               (get_string_default "name" "tool"
                                  fn) );
                           ( "input",
                             a2c_parse_arguments
                               (Option.value
                                  (get_string "arguments" fn)
                                  ~default:"{}") ) ])
                     calls
               | _ -> [])
          in
          push "assistant"
            (if blocks = [] then [ text_block "" ] else blocks)
      | _ -> push "user" [ text_block text ])
    (xp_chat_messages chat);
  let tools =
    List.map
      (fun (name, description, parameters) ->
        xp_obj
          [ ("name", xp_str name);
            ( "description",
              match description with
              | Some text -> xp_str text
              | None -> None );
            ("input_schema", Some parameters) ])
      (xp_chat_tools chat)
  in
  let max_tokens =
    match get "max_tokens" chat with
    | Some _ as value -> value
    | None -> (
        match get "max_completion_tokens" chat with
        | Some _ as value -> value
        | None -> Some (num_int 8192))
  in
  xp_obj
    [ ("model", xp_str model);
      ( "system",
        match List.rev !system with
        | [] -> None
        | parts -> xp_str (String.concat "\n\n" parts) );
      ("messages", xp_arr (List.rev !messages));
      ("tools", if tools = [] then None else xp_arr tools);
      ( "tool_choice",
        match get "tool_choice" chat with
        | Some (Json.String "required") ->
            Some
              (Json.Object [ ("type", Json.String "any") ])
        | Some (Json.String "none") ->
            Some
              (Json.Object [ ("type", Json.String "none") ])
        | Some (Json.String _) ->
            Some
              (Json.Object [ ("type", Json.String "auto") ])
        | Some choice -> (
            match get "function" choice with
            | Some fn -> (
                match get_string "name" fn with
                | Some name ->
                    Some
                      (Json.Object
                         [ ("type", Json.String "tool");
                           ("name", Json.String name) ])
                | None -> None)
            | None -> None)
        | None -> None );
      ("max_tokens", max_tokens);
      ("temperature", get "temperature" chat);
      ("top_p", get "top_p" chat);
      ("stop_sequences", get "stop" chat);
      ("stream", Some (Json.Bool false)) ]

let xp_chat_to_responses chat model =
  let instructions = ref [] in
  let input = ref [] in
  let push item = input := item :: !input in
  List.iter
    (fun message ->
      let role = get_string_default "role" "user" message in
      let text = xp_text_of_content (get "content" message) in
      match role with
      | "system" | "developer" ->
          if text <> "" then
            instructions := text :: !instructions
      | "tool" ->
          push
            (Json.Object
               [ ("type", Json.String "function_call_output");
                 ( "call_id",
                   Json.String
                     (get_string_default "tool_call_id" "call_0"
                        message) );
                 ("output", Json.String text) ])
      | "assistant" ->
          if text <> "" then
            push
              (Json.Object
                 [ ("type", Json.String "message");
                   ("role", Json.String "assistant");
                   ( "content",
                     Json.Array
                       [ Json.Object
                           [ ( "type",
                               Json.String "output_text" );
                             ("text", Json.String text) ] ] ) ]);
          (match get "tool_calls" message with
           | Some (Json.Array calls) ->
               List.iter
                 (fun call ->
                   let fn =
                     Option.value (get "function" call)
                       ~default:Json.Null
                   in
                   push
                     (Json.Object
                        [ ("type", Json.String "function_call");
                          ( "call_id",
                            Json.String
                              (get_string_default "id" "call_0"
                                 call) );
                          ( "name",
                            Json.String
                              (get_string_default "name" "tool"
                                 fn) );
                          ( "arguments",
                            Json.String
                              (get_string_default "arguments"
                                 "{}" fn) ) ]))
                 calls
           | _ -> ())
      | _ ->
          push
            (Json.Object
               [ ("type", Json.String "message");
                 ("role", Json.String role);
                 ( "content",
                   Json.Array
                     [ Json.Object
                         [ ("type", Json.String "input_text");
                           ("text", Json.String text) ] ] ) ]))
    (xp_chat_messages chat);
  let tools =
    List.map
      (fun (name, description, parameters) ->
        xp_obj
          [ ("type", xp_str "function");
            ("name", xp_str name);
            ( "description",
              match description with
              | Some text -> xp_str text
              | None -> None );
            ("parameters", Some parameters) ])
      (xp_chat_tools chat)
  in
  xp_obj
    [ ("model", xp_str model);
      ( "instructions",
        match List.rev !instructions with
        | [] -> None
        | parts -> xp_str (String.concat "\n\n" parts) );
      ("input", xp_arr (List.rev !input));
      ("tools", if tools = [] then None else xp_arr tools);
      ( "tool_choice",
        match get "tool_choice" chat with
        | Some (Json.String _ as value) -> Some value
        | Some choice -> (
            match get "function" choice with
            | Some fn -> (
                match get_string "name" fn with
                | Some name ->
                    Some
                      (Json.Object
                         [ ("type", Json.String "function");
                           ("name", Json.String name) ])
                | None -> None)
            | None -> None)
        | None -> None );
      ( "max_output_tokens",
        match get "max_tokens" chat with
        | Some _ as value -> value
        | None -> get "max_completion_tokens" chat );
      ("temperature", get "temperature" chat);
      ("top_p", get "top_p" chat);
      ("store", Some (Json.Bool false));
      ("stream", Some (Json.Bool false)) ]

let xp_chat_to_gemini chat _model =
  let system = ref [] in
  let contents = ref [] in
  let tool_names_by_id = ref [] in
  let push role parts =
    contents :=
      Json.Object
        [ ("role", Json.String role);
          ("parts", Json.Array parts) ]
      :: !contents
  in
  List.iter
    (fun message ->
      let role = get_string_default "role" "user" message in
      let text = xp_text_of_content (get "content" message) in
      match role with
      | "system" | "developer" ->
          if text <> "" then system := text :: !system
      | "tool" ->
          let call_id =
            get_string_default "tool_call_id" "call_0" message
          in
          let name =
            Option.value
              (List.assoc_opt call_id !tool_names_by_id)
              ~default:"tool"
          in
          push "user"
            [ Json.Object
                [ ( "functionResponse",
                    Json.Object
                      [ ("name", Json.String name);
                        ( "response",
                          Json.Object
                            [ ( "result",
                                Json.String text ) ] ) ] ) ] ]
      | "assistant" ->
          let parts =
            (if text = "" then []
             else
               [ Json.Object [ ("text", Json.String text) ] ])
            @ (match get "tool_calls" message with
               | Some (Json.Array calls) ->
                   List.map
                     (fun call ->
                       let fn =
                         Option.value (get "function" call)
                           ~default:Json.Null
                       in
                       let name =
                         get_string_default "name" "tool" fn
                       in
                       tool_names_by_id :=
                         ( get_string_default "id" "call_0" call,
                           name )
                         :: !tool_names_by_id;
                       Json.Object
                         [ ( "functionCall",
                             Json.Object
                               [ ("name", Json.String name);
                                 ( "args",
                                   a2c_parse_arguments
                                     (Option.value
                                        (get_string "arguments"
                                           fn)
                                        ~default:"{}") ) ] ) ])
                     calls
               | _ -> [])
          in
          push "model"
            (if parts = [] then
               [ Json.Object [ ("text", Json.String "") ] ]
             else parts)
      | _ ->
          push "user"
            [ Json.Object [ ("text", Json.String text) ] ])
    (xp_chat_messages chat);
  let tools =
    match xp_chat_tools chat with
    | [] -> []
    | tools ->
        [ Json.Object
            [ ( "functionDeclarations",
                Json.Array
                  (List.map
                     (fun (name, description, parameters) ->
                       xp_obj
                         [ ("name", xp_str name);
                           ( "description",
                             match description with
                             | Some text -> xp_str text
                             | None -> None );
                           ("parameters", Some parameters) ])
                     tools) ) ] ]
  in
  let generation =
    xp_obj
      [ ( "maxOutputTokens",
          match get "max_tokens" chat with
          | Some _ as value -> value
          | None -> get "max_completion_tokens" chat );
        ("temperature", get "temperature" chat);
        ("topP", get "top_p" chat) ]
  in
  xp_obj
    [ ( "systemInstruction",
        match List.rev !system with
        | [] -> None
        | parts ->
            Some
              (Json.Object
                 [ ( "parts",
                     Json.Array
                       [ Json.Object
                           [ ( "text",
                               Json.String
                                 (String.concat "\n\n" parts) )
                           ] ] ) ]) );
      ("contents", xp_arr (List.rev !contents));
      ("tools", if tools = [] then None else xp_arr tools);
      ( "generationConfig",
        if generation = Json.Object [] then None
        else Some generation ) ]

(* inbound body -> chat canonical; None when unparseable *)
let xp_inbound_to_chat ~inbound ~body ~model =
  match Json.parse body with
  | Ok (Json.Object _ as record) -> (
      match inbound with
      | "openai" -> Some record
      | "openai-response" ->
          Some (xp_responses_to_chat record model)
      | "anthropic" -> (
          match a2c_translate_request body model with
          | Some (chat_body, _, _) -> (
              match Json.parse chat_body with
              | Ok (Json.Object _ as chat) -> Some chat
              | _ -> None)
          | None -> None)
      | _ -> None)
  | _ -> None

let xp_chat_to_target ~target ~chat ~model =
  match target with
  | "anthropic" -> xp_chat_to_anthropic chat model
  | "openai-response" -> xp_chat_to_responses chat model
  | "gemini" -> xp_chat_to_gemini chat model
  | _ ->
      chat
      |> set_field "model" (Json.String model)
      |> set_field "stream" (Json.Bool false)

(* target response JSON -> chat response JSON *)
let xp_target_to_chat ~target ~raw ~model =
  match Json.parse raw with
  | Ok (Json.Object _ as record) -> (
      let usage prompt completion =
        Json.Object
          [ ("prompt_tokens", num_int prompt);
            ("completion_tokens", num_int completion);
            ("total_tokens", num_int (prompt + completion)) ]
      in
      let int_field name json =
        Option.value (get_int name json) ~default:0
      in
      let chat_response text tool_calls finish usage_json =
        Json.Object
          [ ("id", Json.String ("chatcmpl-" ^ a2c_uuid ()));
            ("object", Json.String "chat.completion");
            ("created", num_int 0);
            ("model", Json.String model);
            ( "choices",
              Json.Array
                [ Json.Object
                    [ ("index", num_int 0);
                      ( "message",
                        xp_obj
                          [ ("role", xp_str "assistant");
                            ( "content",
                              if text = "" && tool_calls <> []
                              then Some Json.Null
                              else xp_str text );
                            ( "tool_calls",
                              if tool_calls = [] then None
                              else xp_arr tool_calls ) ] );
                      ("finish_reason", Json.String finish) ] ] );
            ("usage", usage_json) ]
      in
      let tool_call id name arguments =
        Json.Object
          [ ("id", Json.String id);
            ("type", Json.String "function");
            ( "function",
              Json.Object
                [ ("name", Json.String name);
                  ("arguments", Json.String arguments) ] ) ]
      in
      match target with
      | "openai" | "mistral" -> Some record
      | "anthropic" ->
          let blocks =
            match get "content" record with
            | Some (Json.Array blocks) -> blocks
            | _ -> []
          in
          let text =
            blocks
            |> List.filter_map (fun block ->
                   if get_string "type" block = Some "text" then
                     get_string "text" block
                   else None)
            |> String.concat ""
          in
          let tool_calls =
            blocks
            |> List.filter_map (fun block ->
                   if get_string "type" block = Some "tool_use"
                   then
                     Some
                       (tool_call
                          (get_string_default "id" "call_0" block)
                          (get_string_default "name" "tool" block)
                          (Json.to_string
                             (Option.value (get "input" block)
                                ~default:(Json.Object []))))
                   else None)
          in
          let finish =
            match get_string "stop_reason" record with
            | Some "tool_use" -> "tool_calls"
            | Some "max_tokens" -> "length"
            | _ -> "stop"
          in
          let usage_json =
            match get "usage" record with
            | Some usage_json ->
                usage
                  (int_field "input_tokens" usage_json)
                  (int_field "output_tokens" usage_json)
            | None -> usage 0 0
          in
          Some
            (chat_response text tool_calls finish usage_json)
      | "openai-response" ->
          let items =
            match get "output" record with
            | Some (Json.Array items) -> items
            | _ -> []
          in
          let text =
            items
            |> List.concat_map (fun item ->
                   match get "content" item with
                   | Some (Json.Array parts) ->
                       List.filter_map
                         (fun part ->
                           if
                             get_string "type" part
                             = Some "output_text"
                           then get_string "text" part
                           else None)
                         parts
                   | _ -> [])
            |> String.concat ""
          in
          let tool_calls =
            items
            |> List.filter_map (fun item ->
                   if
                     get_string "type" item
                     = Some "function_call"
                   then
                     Some
                       (tool_call
                          (get_string_default "call_id" "call_0"
                             item)
                          (get_string_default "name" "tool" item)
                          (get_string_default "arguments" "{}"
                             item))
                   else None)
          in
          let usage_json =
            match get "usage" record with
            | Some usage_json ->
                usage
                  (int_field "input_tokens" usage_json)
                  (int_field "output_tokens" usage_json)
            | None -> usage 0 0
          in
          Some
            (chat_response text tool_calls
               (if tool_calls = [] then "stop" else "tool_calls")
               usage_json)
      | "gemini" ->
          let candidate =
            match get "candidates" record with
            | Some (Json.Array (first :: _)) -> first
            | _ -> Json.Null
          in
          let parts =
            match get "content" candidate with
            | Some content -> (
                match get "parts" content with
                | Some (Json.Array parts) -> parts
                | _ -> [])
            | None -> []
          in
          let text =
            parts
            |> List.filter_map (fun part ->
                   get_string "text" part)
            |> String.concat ""
          in
          let tool_calls =
            parts
            |> List.filter_map (fun part ->
                   match get "functionCall" part with
                   | Some call ->
                       Some
                         (tool_call
                            ("call_" ^ a2c_uuid ())
                            (get_string_default "name" "tool"
                               call)
                            (Json.to_string
                               (Option.value (get "args" call)
                                  ~default:(Json.Object []))))
                   | None -> None)
          in
          let usage_json =
            match get "usageMetadata" record with
            | Some usage_json ->
                usage
                  (int_field "promptTokenCount" usage_json)
                  (int_field "candidatesTokenCount" usage_json)
            | None -> usage 0 0
          in
          Some
            (chat_response text tool_calls
               (if tool_calls = [] then "stop" else "tool_calls")
               usage_json)
      | _ -> None)
  | _ -> None

(* chat response -> inbound response JSON *)
let xp_chat_to_inbound ~inbound ~chat ~model ~tool_names =
  match inbound with
  | "openai" -> Some (Json.to_string chat)
  | "anthropic" ->
      a2c_translate_response (Json.to_string chat) model
        tool_names
  | "openai-response" ->
      let choice =
        match get "choices" chat with
        | Some (Json.Array (first :: _)) -> first
        | _ -> Json.Null
      in
      let message =
        Option.value (get "message" choice) ~default:Json.Null
      in
      let text = xp_text_of_content (get "content" message) in
      let tool_calls =
        match get "tool_calls" message with
        | Some (Json.Array calls) -> calls
        | _ -> []
      in
      let output =
        (if text = "" && tool_calls <> [] then []
         else
           [ Json.Object
               [ ("type", Json.String "message");
                 ("id", Json.String ("msg_" ^ a2c_uuid ()));
                 ("role", Json.String "assistant");
                 ("status", Json.String "completed");
                 ( "content",
                   Json.Array
                     [ Json.Object
                         [ ("type", Json.String "output_text");
                           ("text", Json.String text);
                           ("annotations", Json.Array []) ] ] ) ] ])
        @ List.map
            (fun call ->
              let fn =
                Option.value (get "function" call)
                  ~default:Json.Null
              in
              Json.Object
                [ ("type", Json.String "function_call");
                  ("id", Json.String ("fc_" ^ a2c_uuid ()));
                  ( "call_id",
                    Json.String
                      (get_string_default "id" "call_0" call) );
                  ( "name",
                    Json.String
                      (get_string_default "name" "tool" fn) );
                  ( "arguments",
                    Json.String
                      (get_string_default "arguments" "{}" fn) );
                  ("status", Json.String "completed") ])
            tool_calls
      in
      let usage_json =
        match get "usage" chat with
        | Some usage_json ->
            Json.Object
              [ ( "input_tokens",
                  num_int
                    (Option.value
                       (get_int "prompt_tokens" usage_json)
                       ~default:0) );
                ( "output_tokens",
                  num_int
                    (Option.value
                       (get_int "completion_tokens" usage_json)
                       ~default:0) );
                ( "total_tokens",
                  num_int
                    (Option.value
                       (get_int "total_tokens" usage_json)
                       ~default:0) ) ]
        | None -> Json.Object []
      in
      Some
        (Json.to_string
           (Json.Object
              [ ("id", Json.String ("resp_" ^ a2c_uuid ()));
                ("object", Json.String "response");
                ("created_at", num_int 0);
                ("status", Json.String "completed");
                ("model", Json.String model);
                ("output", Json.Array output);
                ("usage", usage_json) ]))
  | _ -> None

(* synthesized SSE for a buffered inbound response *)
let xp_synthesize_sse ~inbound ~body ~model =
  match Json.parse body with
  | Ok (Json.Object _ as record) -> (
      let event name json =
        "event: " ^ name ^ "\ndata: " ^ Json.to_string json
        ^ "\n\n"
      in
      match inbound with
      | "openai" ->
          let choice =
            match get "choices" record with
            | Some (Json.Array (first :: _)) -> first
            | _ -> Json.Null
          in
          let message =
            Option.value (get "message" choice)
              ~default:Json.Null
          in
          let text = xp_text_of_content (get "content" message) in
          let tool_calls =
            match get "tool_calls" message with
            | Some (Json.Array calls) -> calls
            | _ -> []
          in
          let chunk delta finish =
            "data: "
            ^ Json.to_string
                (Json.Object
                   [ ( "id",
                       Json.String
                         (get_string_default "id" "chatcmpl-xp"
                            record) );
                     ( "object",
                       Json.String "chat.completion.chunk" );
                     ("created", num_int 0);
                     ("model", Json.String model);
                     ( "choices",
                       Json.Array
                         [ Json.Object
                             [ ("index", num_int 0);
                               ("delta", delta);
                               ( "finish_reason",
                                 match finish with
                                 | Some reason ->
                                     Json.String reason
                                 | None -> Json.Null ) ] ] ) ])
            ^ "\n\n"
          in
          chunk
            (xp_obj
               [ ("role", xp_str "assistant");
                 ( "content",
                   if text = "" then None else xp_str text );
                 ( "tool_calls",
                   if tool_calls = [] then None
                   else
                     xp_arr
                       (List.mapi
                          (fun index call ->
                            set_field "index" (num_int index)
                              call)
                          tool_calls) ) ])
            None
          ^ chunk (Json.Object [])
              (Some
                 (get_string_default "finish_reason" "stop"
                    choice))
          ^ "data: [DONE]\n\n"
      | "openai-response" ->
          let output =
            match get "output" record with
            | Some (Json.Array items) -> items
            | _ -> []
          in
          let created =
            event "response.created"
              (Json.Object
                 [ ("type", Json.String "response.created");
                   ( "response",
                     set_field "status"
                       (Json.String "in_progress")
                       (set_field "output" (Json.Array [])
                          record) ) ])
          in
          let item_events =
            output
            |> List.mapi (fun index item ->
                   let added =
                     event "response.output_item.added"
                       (Json.Object
                          [ ( "type",
                              Json.String
                                "response.output_item.added" );
                            ("output_index", num_int index);
                            ("item", item) ])
                   in
                   let delta =
                     match get_string "type" item with
                     | Some "message" ->
                         let text =
                           match get "content" item with
                           | Some (Json.Array parts) ->
                               parts
                               |> List.filter_map (fun part ->
                                      get_string "text" part)
                               |> String.concat ""
                           | _ -> ""
                         in
                         event "response.output_text.delta"
                           (Json.Object
                              [ ( "type",
                                  Json.String
                                    "response.output_text.delta" );
                                ("output_index", num_int index);
                                ("content_index", num_int 0);
                                ("delta", Json.String text) ])
                     | Some "function_call" ->
                         event
                           "response.function_call_arguments.delta"
                           (Json.Object
                              [ ( "type",
                                  Json.String
                                    "response.function_call_arguments.delta" );
                                ("output_index", num_int index);
                                ( "delta",
                                  Json.String
                                    (get_string_default
                                       "arguments" "{}" item) ) ])
                     | _ -> ""
                   in
                   let done_ =
                     event "response.output_item.done"
                       (Json.Object
                          [ ( "type",
                              Json.String
                                "response.output_item.done" );
                            ("output_index", num_int index);
                            ("item", item) ])
                   in
                   added ^ delta ^ done_)
            |> String.concat ""
          in
          created ^ item_events
          ^ event "response.completed"
              (Json.Object
                 [ ("type", Json.String "response.completed");
                   ("response", record) ])
      | "anthropic" ->
          let blocks =
            match get "content" record with
            | Some (Json.Array blocks) -> blocks
            | _ -> []
          in
          let start =
            event "message_start"
              (Json.Object
                 [ ("type", Json.String "message_start");
                   ( "message",
                     set_field "content" (Json.Array [])
                       (set_field "stop_reason" Json.Null record) )
                 ])
          in
          let block_events =
            blocks
            |> List.mapi (fun index block ->
                   let block_type =
                     get_string_default "type" "text" block
                   in
                   let start_block =
                     if block_type = "tool_use" then
                       set_field "input" (Json.Object []) block
                     else
                       Json.Object
                         [ ("type", Json.String "text");
                           ("text", Json.String "") ]
                   in
                   let delta =
                     if block_type = "tool_use" then
                       Json.Object
                         [ ("type", Json.String "input_json_delta");
                           ( "partial_json",
                             Json.String
                               (Json.to_string
                                  (Option.value
                                     (get "input" block)
                                     ~default:(Json.Object []))) )
                         ]
                     else
                       Json.Object
                         [ ("type", Json.String "text_delta");
                           ( "text",
                             Json.String
                               (get_string_default "text" ""
                                  block) ) ]
                   in
                   event "content_block_start"
                     (Json.Object
                        [ ( "type",
                            Json.String "content_block_start" );
                          ("index", num_int index);
                          ("content_block", start_block) ])
                   ^ event "content_block_delta"
                       (Json.Object
                          [ ( "type",
                              Json.String "content_block_delta" );
                            ("index", num_int index);
                            ("delta", delta) ])
                   ^ event "content_block_stop"
                       (Json.Object
                          [ ( "type",
                              Json.String "content_block_stop" );
                            ("index", num_int index) ]))
            |> String.concat ""
          in
          start ^ block_events
          ^ event "message_delta"
              (Json.Object
                 [ ("type", Json.String "message_delta");
                   ( "delta",
                     Json.Object
                       [ ( "stop_reason",
                           Json.String
                             (get_string_default "stop_reason"
                                "end_turn" record) ) ] );
                   ( "usage",
                     Option.value (get "usage" record)
                       ~default:(Json.Object []) ) ])
          ^ event "message_stop"
              (Json.Object
                 [ ("type", Json.String "message_stop") ])
      | _ -> body)
  | _ -> body


let handle_kiro_adapter sock ~headers ~body ~provider_name
    ~group_name ~group ~token =
  let target =
    Option.value (header_value headers "x-amz-target")
      ~default:""
  in
  let operation =
    match String.rindex_opt target '.' with
    | Some i ->
        String.sub target (i + 1) (String.length target - i - 1)
    | None -> target
  in
  let models = adapter_models group in
  let default_model = adapter_default_model group in
  let profile_arn =
    "arn:aws:codewhisperer:us-east-1:000000000000:profile/"
    ^ adapter_uuid ()
  in
  let reply_json status json =
    send_all sock
      (Printf.sprintf
         "HTTP/1.1 %d Status\r\nContent-Type: \
          application/x-amz-json-1.0\r\nContent-Length: %d\r\n\
          Connection: close\r\n\r\n%s"
         status
         (String.length (Json.to_string json))
         (Json.to_string json))
  in
  match operation with
  | "ListAvailableModels" ->
      reply_json 200
        (Json.Object
           [ ( "models",
               Json.Array
                 (List.map
                    (fun model ->
                      Json.Object
                        [ ("modelId", Json.String model);
                          ("modelName", Json.String model);
                          ("description", Json.String model);
                          ("contextWindowTokens", num_int 200000);
                          ("rateMultiplier", num_int 1);
                          ("rateUnit", Json.String "Credit");
                          ( "additionalModelRequestFieldsSchema",
                            Json.Object
                              [ ("type", Json.String "object");
                                ( "properties",
                                  Json.Object
                                    [ ( "reasoning",
                                        Json.Object
                                          [ ("type", Json.String "object");
                                            ( "properties",
                                              Json.Object
                                                [ ( "effort",
                                                    Json.Object
                                                      [ ( "type",
                                                          Json.String
                                                            "string" );
                                                        ( "enum",
                                                          Json.Array
                                                            [ Json.String "low";
                                                              Json.String "medium";
                                                              Json.String "high" ] );
                                                        ( "default",
                                                          Json.String
                                                            "medium" ) ] )
                                                ] ) ] ) ] ) ] ) ])
                    models) );
             ("defaultModel", Json.String default_model) ])
  | "GetProfile" | "ListAvailableProfiles" ->
      reply_json 200
        (Json.Object
           [ ("profileArn", Json.String profile_arn);
             ("profileName", Json.String "Codex Ultra");
             ("email", Json.String "local@codex-ultra");
             ("authMethod", Json.String "ApiKey") ])
  | "GetUserPreference" | "GetFeatureConfiguration"
  | "GetEffectiveEnterpriseManagementResourceWithToken" ->
      reply_json 200 (Json.Object [])
  | "GetUsageLimits" ->
      reply_json 200
        (Json.Object [ ("usageLimits", Json.Array []) ])
  | "InvokeMCP" ->
      let rpc =
        match Json.parse body with Ok json -> json | Error _ -> Json.Object []
      in
      let result =
        match get_string "method" rpc with
        | Some "tools/list" ->
            Json.Object [ ("tools", Json.Array []) ]
        | Some "initialize" ->
            Json.Object
              [ ("protocolVersion", Json.String "2024-11-05");
                ( "capabilities",
                  Json.Object [ ("tools", Json.Object []) ] );
                ( "serverInfo",
                  Json.Object
                    [ ("name", Json.String "Codex Ultra");
                      ("version", Json.String "1") ] ) ]
        | _ -> Json.Object []
      in
      reply_json 200
        (Json.Object
           [ ("jsonrpc", Json.String "2.0");
             ( "id",
               Option.value (get "id" rpc) ~default:Json.Null );
             ("result", result) ])
  | "GenerateAssistantResponse" -> (
      let parsed =
        match Json.parse body with
        | Ok json -> json
        | Error _ -> Json.Object []
      in
      match kiro_chat_request parsed group with
      | Error message ->
          reply_json 400
            (Json.Object [ ("message", Json.String message) ])
      | Ok request ->
          send_all sock
            "HTTP/1.1 200 Status\r\nContent-Type: \
             application/vnd.amazon.eventstream\r\n\
             Transfer-Encoding: chunked\r\nConnection: \
             close\r\n\r\n";
          let send_frame event payload =
            let frame =
              aws_event_frame event (Json.to_string payload)
            in
            send_all sock
              (Printf.sprintf "%x\r\n%s\r\n"
                 (String.length frame) frame)
          in
          let model_id =
            Option.value (get_string "model" request) ~default:""
          in
          let tools = Hashtbl.create 8 in
          let tool_order = ref [] in
          let port =
            match Unix.getsockname sock with
            | Unix.ADDR_INET (_, port) -> port
            | _ -> 0
          in
          let result =
            adapter_chat_stream ~port ~provider_name ~group_name
              ~token ~request
              ~on_text:(fun text ->
                send_frame "assistantResponseEvent"
                  (Json.Object
                     [ ("content", Json.String text);
                       ("modelId", Json.String model_id) ]))
              ~on_reasoning:(fun text ->
                send_frame "reasoningContentEvent"
                  (Json.Object [ ("text", Json.String text) ]))
              ~on_tool:(fun ~index ~id ~name ~args ->
                let entry =
                  match Hashtbl.find_opt tools index with
                  | Some entry -> entry
                  | None ->
                      let entry = (ref id, ref name, Buffer.create 64) in
                      Hashtbl.add tools index entry;
                      tool_order := index :: !tool_order;
                      entry
                in
                let id_ref, name_ref, buf = entry in
                if id <> "" then id_ref := id;
                if name <> "" then name_ref := name;
                Buffer.add_string buf args)
          in
          (match result with
           | Ok usage ->
               List.iter
                 (fun index ->
                   let id_ref, name_ref, buf =
                     Hashtbl.find tools index
                   in
                   if !name_ref <> "" then
                     send_frame "toolUseEvent"
                       (Json.Object
                          [ ("name", Json.String !name_ref);
                            ( "toolUseId",
                              Json.String
                                (if !id_ref = "" then
                                   "call_" ^ secure_random_hex 6
                                 else !id_ref) );
                            ( "input",
                              Json.String
                                (let text = Buffer.contents buf in
                                 if text = "" then "{}" else text) );
                            ("stop", Json.Bool true) ]))
                 (List.rev !tool_order);
               let total =
                 Option.value (get_int "total_tokens" usage)
                   ~default:0
               in
               send_frame "meteringEvent"
                 (Json.Object
                    [ ("usage", num_int total);
                      ("unit", Json.String "credit");
                      ("unitPlural", Json.String "credits") ]);
               send_frame "contextUsageEvent"
                 (Json.Object
                    [ ("contextUsagePercentage", num_int 0) ])
           | Error message ->
               send_frame "internalServerException"
                 (Json.Object
                    [ ("message", Json.String message) ]));
          send_all sock "0\r\n\r\n")
  | _ ->
      reply_json 400
        (Json.Object
           [ ( "message",
               Json.String
                 ("unsupported operation: "
                  ^ if target = "" then "(no target)" else target)
             ) ])

(* ---- auggie (Augment redirector) ---- *)

let rec auggie_text_of = function
  | Json.String text -> text
  | Json.Array items ->
      items
      |> List.map (fun item ->
             match item with
             | Json.String text -> text
             | Json.Object _ -> (
                 match get_string "text" item with
                 | Some text -> text
                 | None -> (
                     match get_string "content" item with
                     | Some text -> text
                     | None ->
                         Option.value
                           (get_string "message" item)
                           ~default:""))
             | _ -> "")
      |> List.filter (fun text -> text <> "")
      |> String.concat "\n"
  | Json.Object _ as json -> (
      match
        List.find_map
          (fun key -> get_string key json)
          [ "text"; "content"; "message"; "prompt"; "query";
            "input" ]
      with
      | Some text -> text
      | None -> "")
  | _ -> ""

let auggie_node_text node =
  match get "text_node" node with
  | Some text_node ->
      let text =
        auggie_text_of
          (Option.value (get "content" text_node)
             ~default:
               (Option.value (get "text" text_node)
                  ~default:Json.Null))
      in
      if text <> "" then text
      else
        auggie_text_of
          (Option.value (get "content" node)
             ~default:Json.Null)
  | None ->
      auggie_text_of
        (Option.value (get "content" node) ~default:Json.Null)

let auggie_chat_request body group =
  let messages = ref [] in
  let push msg = messages := msg :: !messages in
  let tool_result_of node =
    let result =
      List.find_map
        (fun key -> get key node)
        [ "tool_result_node"; "tool_result"; "tool_use_result";
          "toolUseResult" ]
    in
    match result with
    | None -> None
    | Some result ->
        let id =
          List.find_map
            (fun key -> get_string key result)
            [ "tool_use_id"; "tool_call_id"; "id" ]
        in
        (match id with
         | None -> None
         | Some id ->
             let content =
               List.find_map
                 (fun key ->
                   match get key result with
                   | Some (Json.String text) when text <> "" ->
                       Some text
                   | _ -> None)
                 [ "content"; "result"; "output"; "text" ]
             in
             Some
               (Json.Object
                  [ ("role", Json.String "tool");
                    ("tool_call_id", Json.String id);
                    ( "content",
                      Json.String
                        (Option.value content
                           ~default:(Json.to_string result)) ) ]))
  in
  let tool_use_of node =
    match get "tool_use" node with
    | None -> None
    | Some tool_use ->
        let name =
          List.find_map
            (fun key -> get_string key tool_use)
            [ "tool_name"; "name" ]
        in
        (match name with
         | None -> None
         | Some name ->
             let id =
               Option.value
                 (List.find_map
                    (fun key -> get_string key tool_use)
                    [ "tool_use_id"; "id" ])
                 ~default:("call_" ^ secure_random_hex 6)
             in
             let args =
               match
                 List.find_map
                   (fun key -> get key tool_use)
                   [ "input_json"; "arguments"; "input" ]
               with
               | Some (Json.String text) -> text
               | Some json -> Json.to_string json
               | None -> "{}"
             in
             Some
               (Json.Object
                  [ ("id", Json.String id);
                    ("type", Json.String "function");
                    ( "function",
                      Json.Object
                        [ ("name", Json.String name);
                          ("arguments", Json.String args) ] ) ]))
  in
  let history =
    match get "chat_history" body with
    | Some _ as found -> json_array found
    | None -> json_array (get "history" body)
  in
  List.iter
    (fun record ->
      let request_nodes = json_array (get "request_nodes" record) in
      let response_nodes =
        json_array (get "response_nodes" record)
      in
      List.iter
        (fun node ->
          match tool_result_of node with
          | Some msg -> push msg
          | None -> ())
        request_nodes;
      let user_text =
        let joined =
          request_nodes |> List.map auggie_node_text
          |> List.filter (fun text -> text <> "")
          |> String.concat "\n"
        in
        if joined <> "" then joined
        else
          auggie_text_of
            (Option.value (get "request_message" record)
               ~default:Json.Null)
      in
      if user_text <> "" then
        push
          (Json.Object
             [ ("role", Json.String "user");
               ("content", Json.String user_text) ]);
      let assistant_text =
        let joined =
          response_nodes |> List.map auggie_node_text
          |> List.filter (fun text -> text <> "")
          |> String.concat "\n"
        in
        if joined <> "" then joined
        else
          auggie_text_of
            (Option.value (get "response_text" record)
               ~default:Json.Null)
      in
      let calls =
        List.filter_map tool_use_of response_nodes
      in
      if assistant_text <> "" || calls <> [] then
        push
          (Json.Object
             ([ ("role", Json.String "assistant");
                ( "content",
                  if assistant_text = "" then Json.Null
                  else Json.String assistant_text ) ]
              @
              if calls = [] then []
              else [ ("tool_calls", Json.Array calls) ])))
    history;
  List.iter
    (fun node ->
      match tool_result_of node with
      | Some msg -> push msg
      | None -> ())
    (json_array (get "nodes" body));
  List.iter
    (fun entry ->
      let role_raw =
        String.lowercase_ascii
          (Option.value
             (match get_string "role" entry with
              | Some role -> Some role
              | None -> get_string "speaker" entry)
             ~default:"user")
      in
      let role =
        match role_raw with
        | "assistant" | "agent" | "bot" -> "assistant"
        | "system" | "developer" -> "system"
        | _ -> "user"
      in
      let content =
        auggie_text_of
          (Option.value (get "content" entry) ~default:Json.Null)
      in
      if content <> "" then
        push
          (Json.Object
             [ ("role", Json.String role);
               ("content", Json.String content) ]))
    (json_array (get "messages" body));
  let current =
    let from_keys =
      List.find_map
        (fun key ->
          let text =
            String.trim
              (auggie_text_of
                 (Option.value (get key body) ~default:Json.Null))
          in
          if text = "" then None else Some text)
        [ "message"; "request_message"; "current_message";
          "prompt"; "query"; "input" ]
    in
    match from_keys with
    | Some text -> text
    | None ->
        let nodes =
          match json_array (get "request_nodes" body) with
          | [] -> json_array (get "nodes" body)
          | nodes -> nodes
        in
        nodes |> List.map auggie_node_text
        |> List.filter (fun text -> text <> "")
        |> String.concat "\n" |> String.trim
  in
  if current <> "" then begin
    let duplicate =
      match !messages with
      | last :: _ -> get_string "content" last = Some current
      | [] -> false
    in
    if not duplicate then
      push
        (Json.Object
           [ ("role", Json.String "user");
             ("content", Json.String current) ])
  end;
  if !messages = [] then
    push
      (Json.Object
         [ ("role", Json.String "user");
           ("content", Json.String "(empty request)") ]);
  let tools =
    json_array (get "tool_definitions" body)
    |> List.filter_map (fun tool ->
           match get_string "name" tool with
           | None | Some "" -> None
           | Some name ->
               let schema =
                 List.find_map
                   (fun key ->
                     match get key tool with
                     | Some (Json.Object _ as schema) -> Some schema
                     | Some (Json.String text) -> (
                         match Json.parse text with
                         | Ok (Json.Object _ as schema) ->
                             Some schema
                         | _ -> None)
                     | _ -> None)
                   [ "input_schema_json"; "input_schema";
                     "parameters" ]
               in
               Some
                 (Json.Object
                    [ ("type", Json.String "function");
                      ( "function",
                        Json.Object
                          [ ("name", Json.String name);
                            ( "description",
                              Json.String
                                (Option.value
                                   (get_string "description" tool)
                                   ~default:"") );
                            ( "parameters",
                              Option.value schema
                                ~default:
                                  (Json.Object
                                     [ ( "type",
                                         Json.String "object" );
                                       ( "properties",
                                         Json.Object [] ) ]) ) ] ) ]))
  in
  Json.Object
    ([ ("model", Json.String (adapter_default_model group));
       ("messages", Json.Array (List.rev !messages));
       ("stream", Json.Bool true);
       ( "stream_options",
         Json.Object [ ("include_usage", Json.Bool true) ] ) ]
     @
     if tools = [] then []
     else
       [ ("tools", Json.Array tools);
         ("tool_choice", Json.String "auto") ])

let auggie_fake_models group =
  let model = adapter_default_model group in
  let registry =
    Json.Object
      (List.mapi
         (fun index name ->
           ( name,
             Json.Object
               [ ("displayName", Json.String (name ^ " (relay)"));
                 ("shortName", Json.String name);
                 ("modelGroup", Json.String "default");
                 ("modelGroupPriority", num_int 0);
                 ("priority", num_int index);
                 ("costTier", num_int 0);
                 ("badges", Json.Array []);
                 ("isNew", Json.Bool false);
                 ("isLegacyModel", Json.Bool false);
                 ("isDefault", Json.Bool (name = model));
                 ("disabled", Json.Bool false);
                 ("humanName", Json.String name);
              ( "description",
                Json.String
                  "OpenAI-compatible upstream model via \
                   auggie-redirector" );
              ("encoding", Json.String "o200k_base");
                 ("context", num_int 200000);
                 ("maxOutput", num_int 16000) ] ))
         (adapter_models group))
  in
  Json.Object
    [ ("default_model", Json.String model);
      ( "models",
        Json.Array
          (List.map
             (fun name ->
               Json.Object
                 [ ("name", Json.String name);
                   ("internal_name", Json.String name);
                   ("suggested_prefix_char_count", num_int 12000);
                   ("suggested_suffix_char_count", num_int 12000);
                   ("completion_timeout_ms", num_int 600000) ])
             (adapter_models group)) );
      ( "feature_flags",
        Json.Object
          [ ("additional_chat_models", Json.String model);
            ("agent_chat_model", Json.String model);
            ("enable_model_registry", Json.Bool true);
            ( "model_info_registry",
              Json.String (Json.to_string registry) );
            ("enable_hindsight", Json.Bool false);
            ( "history_summary_params",
              Json.String "{}" );
            ("history_summary_min_version", Json.String "1");
            ( "cli_chat_stream_retry_hard_stop_ms",
              num_int 60000 );
            ("bypass_language_filter", Json.Bool true);
            ("small_sync_threshold", num_int 1048576);
            ("big_sync_threshold", num_int 10485760);
            ("max_upload_size_bytes", num_int 104857600);
            ("cli_enable_sentry", Json.Bool false);
            ("beachhead_enable_sentry", Json.Bool false);
            ( "use_intake_service_for_file_walk",
              Json.Bool false );
            ( "cli_enable_worker_thread_path_filter",
              Json.Bool false ) ] );
      ("user_tier", Json.String "ENTERPRISE_TIER");
      ( "user",
        Json.Object
          [ ("id", Json.String "user_auggie_launch_local");
            ("email", Json.String "proxy@example.local") ] );
      ( "bootstrap_settings",
        Json.Object
          [ ( "repository_allowlist_settings",
              Json.Object
                [ ("repository_urls", Json.Array []);
                  ("is_deny_list", Json.Bool false) ] ) ] ) ]

let auggie_fake_generic path =
  if path = "get-credit-info" then
    Json.Object
      [ ( "credits",
          Json.Object
            [ ("remaining", num_int 999999);
              ("used", num_int 0); ("limit", num_int 999999) ] );
        ( "subscription",
          Json.Object
            [ ("status", Json.String "active");
              ("tier", Json.String "enterprise") ] ) ]
  else if path = "get-billing-summary" then
    Json.Object
      [ ( "billing_summary",
          Json.Object
            [ ("status", Json.String "active");
              ("plan", Json.String "enterprise");
              ("usage", num_int 0);
              ("limit", num_int 999999) ] ) ]
  else if path = "context-canvas/list" then
    Json.Object
      [ ("canvases", Json.Array []);
        ("context_canvases", Json.Array []);
        ("next_page_token", Json.String "") ]
  else if adapter_starts_with path "settings/" then
    Json.Object
      [ ("settings", Json.Object []);
        ("configs", Json.Array []);
        ("permissions", Json.Array []);
        ("allowed", Json.Bool true) ]
  else if
    adapter_starts_with path "tenant-secrets/"
    || adapter_starts_with path "user-secrets/"
  then
    Json.Object
      [ ("secrets", Json.Array []); ("ok", Json.Bool true) ]
  else if adapter_starts_with path "remote-agents/" then
    Json.Object
      [ ("agents", Json.Array []);
        ("remote_agents", Json.Array []);
        ("messages", Json.Array []);
        ("chat_history", Json.Array []) ]
  else if adapter_starts_with path "cloud-agents/" then
    Json.Object
      [ ("agents", Json.Array []); ("messages", Json.Array []);
        ("ok", Json.Bool true) ]
  else if adapter_starts_with path "agent-workspace/" then
    Json.Object
      [ ("updates", Json.Array []); ("events", Json.Array []);
        ("last_seq_id", num_int 0); ("ok", Json.Bool true) ]
  else if path = "checkpoint-blobs" then
    Json.Object
      [ ( "new_checkpoint_id",
          Json.String ("checkpoint_" ^ adapter_uuid ()) ) ]
  else if
    path = "agents/list-remote-tools"
    || path = "agents/check-tool-safety"
  then
    Json.Object
      [ ("tools", Json.Array []); ("is_safe", Json.Bool true);
        ("ok", Json.Bool true) ]
  else if path = "chat/exchanges/list" then
    Json.Object [ ("chat_history", Json.Array []) ]
  else Json.Object [ ("ok", Json.Bool true) ]

let handle_auggie_adapter sock ~meth ~rest ~body ~provider_name
    ~group_name ~group ~token =
  let path = String.concat "/" rest in
  let reply_json status json =
    send_json sock status (Json.to_string json)
  in
  if meth = "HEAD" then
    send_all sock
      "HTTP/1.1 200 Status\r\nContent-Length: 0\r\n\
       Connection: close\r\n\r\n"
  else if meth = "GET" then
    if path = "" || path = "health" then
      reply_json 200
        (Json.Object
           [ ("ok", Json.Bool true);
             ("service", Json.String "auggie-redirector");
             ("indexing_mode", Json.String "complete") ])
    else if
      List.mem path [ "get-models"; "models"; "model-config" ]
    then reply_json 200 (auggie_fake_models group)
    else reply_json 200 (auggie_fake_generic path)
  else if meth = "POST" then begin
    let parsed =
      match Json.parse body with
      | Ok json -> json
      | Error _ -> Json.Object []
    in
    if
      path = "token" || path = "auth/token"
      || Filename.check_suffix path "/token"
    then
      reply_json 200
        (Json.Object
           [ ("access_token", Json.String token);
             ("token_type", Json.String "Bearer");
             ("expires_in", num_int 31536000);
             ( "scope",
               Json.String "email profile offline_access" ) ])
    else if
      List.mem path [ "get-models"; "models"; "model-config" ]
    then reply_json 200 (auggie_fake_models group)
    else if path = "find-missing" then
      reply_json 200
        (Json.Object
           [ ("unknown_memory_names", Json.Array []);
             ("nonindexed_blob_names", Json.Array []) ])
    else if path = "batch-upload" then
      reply_json 200
        (Json.Object [ ("blob_names", Json.Array []) ])
    else if
      List.mem path
        [ "completion/resolve"; "completion/cancel";
          "resolve-completions" ]
    then reply_json 200 (Json.Object [ ("ok", Json.Bool true) ])
    else if
      List.mem path
        [ "chat-stream"; "prompt-enhancer"; "chat";
          "remote-agents/chat"; "completion";
          "completion/request"; "completion/complete";
          "chat-input-completion" ]
    then begin
      let streaming =
        path = "chat-stream" || path = "prompt-enhancer"
      in
      let request = auggie_chat_request parsed group in
      let request_id = adapter_uuid () in
      let text_buf = Buffer.create 1024 in
      let tools = Hashtbl.create 8 in
      let tool_order = ref [] in
      if streaming then begin
        send_all sock
          "HTTP/1.1 200 Status\r\nContent-Type: \
           application/json; charset=utf-8\r\nCache-Control: \
           no-cache\r\nTransfer-Encoding: chunked\r\n\
           Connection: close\r\n\r\n";
        let write_chunk json =
          let line = Json.to_string json ^ "\n" in
          send_all sock
            (Printf.sprintf "%x\r\n%s\r\n"
               (String.length line) line)
        in
        write_chunk
          (Json.Object
             [ ("text", Json.String "");
               ("heartbeat", Json.Bool true);
               ("request_id", Json.String request_id) ]);
        let port =
          match Unix.getsockname sock with
          | Unix.ADDR_INET (_, port) -> port
          | _ -> 0
        in
        let result =
          adapter_chat_stream ~port ~provider_name ~group_name
            ~token ~request
            ~on_text:(fun text ->
              Buffer.add_string text_buf text;
              write_chunk
                (Json.Object
                   [ ("text", Json.String text);
                     ("delta", Json.String text);
                     ("request_id", Json.String request_id) ]))
            ~on_reasoning:(fun _ -> ())
            ~on_tool:(fun ~index ~id ~name ~args ->
              let entry =
                match Hashtbl.find_opt tools index with
                | Some entry -> entry
                | None ->
                    let entry =
                      (ref id, ref name, Buffer.create 64)
                    in
                    Hashtbl.add tools index entry;
                    tool_order := index :: !tool_order;
                    entry
              in
              let id_ref, name_ref, buf = entry in
              if id <> "" then id_ref := id;
              if name <> "" then name_ref := name;
              Buffer.add_string buf args)
        in
        let text = Buffer.contents text_buf in
        let nodes = ref [] in
        if text <> "" then
          nodes :=
            Json.Object
              [ ("id", num_int 1); ("type", num_int 0);
                ("content", Json.String text) ]
            :: !nodes;
        let next_id = ref (List.length !nodes + 1) in
        List.iter
          (fun index ->
            let id_ref, name_ref, buf = Hashtbl.find tools index in
            if !name_ref <> "" then begin
              nodes :=
                Json.Object
                  [ ("id", num_int !next_id);
                    ("type", num_int 5);
                    ( "tool_use",
                      Json.Object
                        [ ("tool_name", Json.String !name_ref);
                          ( "tool_use_id",
                            Json.String
                              (if !id_ref = "" then
                                 "call_" ^ secure_random_hex 6
                               else !id_ref) );
                          ( "input_json",
                            Json.String
                              (let args = Buffer.contents buf in
                               if args = "" then "{}" else args) )
                        ] ) ]
                :: !nodes;
              incr next_id
            end)
          (List.rev !tool_order);
        let usage =
          match result with Ok usage -> usage | Error _ -> Json.Null
        in
        let prompt_tokens =
          Option.value (get_int "prompt_tokens" usage) ~default:0
        in
        let completion_tokens =
          Option.value (get_int "completion_tokens" usage)
            ~default:0
        in
        let token_usage =
          Json.Object
            [ ("input_tokens", num_int prompt_tokens);
              ("output_tokens", num_int completion_tokens);
              ("cache_read_input_tokens", num_int 0);
              ("cache_creation_input_tokens", num_int 0);
              ("system_prompt_tokens", num_int 0);
              ("chat_history_tokens", num_int 0);
              ("current_message_tokens", num_int prompt_tokens);
              ("tool_definitions_tokens", num_int 0);
              ("tool_result_tokens", num_int 0);
              ( "assistant_response_tokens",
                num_int completion_tokens );
              ("max_context_tokens", num_int 200000);
              ("max_output_tokens", num_int 16000) ]
        in
        nodes :=
          Json.Object
            [ ("id", num_int 10000); ("type", num_int 10);
              ("token_usage", token_usage) ]
          :: !nodes;
        (match result with
         | Error message ->
             write_chunk
               (Json.Object
                  [ ("error", Json.String "upstream_error");
                    ("message", Json.String message);
                    ("request_id", Json.String request_id) ])
         | Ok _ -> ());
        write_chunk
          (Json.Object
             [ ("text", Json.String text);
               ("response_text", Json.String text);
               ("completion", Json.String text);
               ("request_id", Json.String request_id);
               ("requestId", Json.String request_id);
               ( "stop_reason",
                 Json.String
                   (if !tool_order = [] then "stop"
                    else "tool_use") );
               ("token_usage", token_usage);
               ( "total_tokens",
                 num_int (prompt_tokens + completion_tokens) );
               ("nodes", Json.Array (List.rev !nodes));
               ("done", Json.Bool true) ]);
        send_all sock "0\r\n\r\n"
      end
      else begin
        let port =
          match Unix.getsockname sock with
          | Unix.ADDR_INET (_, port) -> port
          | _ -> 0
        in
        let result =
          adapter_chat_stream ~port ~provider_name ~group_name
            ~token ~request
            ~on_text:(Buffer.add_string text_buf)
            ~on_reasoning:(fun _ -> ())
            ~on_tool:(fun ~index ~id ~name ~args ->
              let entry =
                match Hashtbl.find_opt tools index with
                | Some entry -> entry
                | None ->
                    let entry =
                      (ref id, ref name, Buffer.create 64)
                    in
                    Hashtbl.add tools index entry;
                    tool_order := index :: !tool_order;
                    entry
              in
              let id_ref, name_ref, buf = entry in
              if id <> "" then id_ref := id;
              if name <> "" then name_ref := name;
              Buffer.add_string buf args)
        in
        match result with
        | Error message ->
            reply_json 502
              (Json.Object
                 [ ("error", Json.String "upstream_error");
                   ("message", Json.String message) ])
        | Ok usage ->
            let text = Buffer.contents text_buf in
            let nodes = ref [] in
            if text <> "" then
              nodes :=
                Json.Object
                  [ ("id", num_int 1); ("type", num_int 0);
                    ("content", Json.String text) ]
                :: !nodes;
            let next_id = ref (List.length !nodes + 1) in
            List.iter
              (fun index ->
                let id_ref, name_ref, buf =
                  Hashtbl.find tools index
                in
                if !name_ref <> "" then begin
                  nodes :=
                    Json.Object
                      [ ("id", num_int !next_id);
                        ("type", num_int 5);
                        ( "tool_use",
                          Json.Object
                            [ ( "tool_name",
                                Json.String !name_ref );
                              ( "tool_use_id",
                                Json.String
                                  (if !id_ref = "" then
                                     "call_" ^ secure_random_hex 6
                                   else !id_ref) );
                              ( "input_json",
                                Json.String
                                  (let args =
                                     Buffer.contents buf
                                   in
                                   if args = "" then "{}"
                                   else args) ) ] ) ]
                    :: !nodes;
                  incr next_id
                end)
              (List.rev !tool_order);
            reply_json 200
              (Json.Object
                 [ ("text", Json.String text);
                   ("response_text", Json.String text);
                   ("completion", Json.String text);
                   ("request_id", Json.String request_id);
                   ("requestId", Json.String request_id);
                   ( "stop_reason",
                     Json.String
                       (if !tool_order = [] then "stop"
                        else "tool_use") );
                   ("usage", usage);
                   ("nodes", Json.Array (List.rev !nodes)) ])
      end
    end
    else reply_json 200 (auggie_fake_generic path)
  end
  else reply_json 200 (auggie_fake_generic path)


let forward_request sock ~meth ~path ~query ~headers ~body =
  let started = Unix.gettimeofday () in
  let segments =
    String.split_on_char '/' path
    |> List.filter (fun part -> part <> "")
    |> List.map url_decode_segment
  in
  let model =
    match body_model body with
    | "" -> path_model segments
    | model -> model
  in
  (* final outcome for the single request-log line *)
  let log_provider = ref "" in
  let log_group = ref "" in
  let log_key = ref "" in
  let log_status = ref None in
  let log_ratio = ref 1.0 in
  let log_usage = ref None in
  let log_cost = ref None in
  let attempts = ref 0 in
  let reply status body =
    log_status := Some status;
    send_json sock status body
  in
  (* internal opencode route /cxu/<provider>/<group>/... and
     the original cxu external-client route
     /api/relay-gateway/<provider>/<group>/... (codex/claude/
     agy/pi/meta exports point here). External clients must
     present the exact gateway token: the /connect
     explicit-key fallback below is internal-only, otherwise
     any wrong token would be forwarded upstream as a key. *)
  let external_route, segments =
    match segments with
    | "api" :: "relay-gateway" :: tail -> (true, "cxu" :: tail)
    | _ -> (false, segments)
  in
  (match segments with
   | "cxu" :: provider_name :: group_name :: rest ->
       log_provider := provider_name;
       log_group := group_name;
       let store = load_store () in
       (* A key set through opencode /connect for a synced
          cxu-* entry is stored as a credential and, per
          original precedence (stored credential > env >
          config options.apiKey), replaces the gateway token
          on the wire. Treat any non-token presented key as
          the explicit upstream key for this request only:
          single attempt, no pool failover, no auto-ban, not
          persisted. Deleting the /connect account restores
          gateway-token + pool rotation. *)
       let presented_key =
         List.find_map
           (fun (name, value) ->
             let name = String.lowercase_ascii name in
             let value = String.trim value in
             if name = "authorization" then
               let prefix = "Bearer " in
               if
                 String.length value > String.length prefix
                 && String.sub value 0 (String.length prefix)
                    = prefix
               then
                 Some
                   (String.trim
                      (String.sub value (String.length prefix)
                         (String.length value
                        - String.length prefix)))
               else None
             else if
               (name = "x-api-key" || name = "x-goog-api-key")
               && value <> ""
             then Some value
             else None)
           headers
       in
       let explicit_key =
         if external_route then None
         else
           match (gateway_token store, presented_key) with
           | _, None -> None
           | Some token, Some key when key = token -> None
           | _, Some key -> Some key
       in
       let authorized =
         match gateway_token store with
         | None | Some "" -> not external_route
         | Some token ->
             if external_route then presented_key = Some token
             else presented_key <> None
       in
       if not authorized then
         reply 401
           (error_body "cxu: gateway token required (run sync)")
       else
         (match find_provider store provider_name with
          | None ->
              reply 404
                (error_body ("cxu: no provider " ^ provider_name))
          | Some provider when provider_trashed provider ->
              reply 404
                (error_body
                   ("cxu: provider in trash: " ^ provider_name))
          | Some provider
            when (match rest with
                  | "kiro" :: _ | "auggie" :: _ -> true
                  | _ -> false) -> (
              match find_group provider group_name with
              | None ->
                  reply 404
                    (error_body ("cxu: no group " ^ group_name))
              | Some group ->
                  let token =
                    Option.value (gateway_token store) ~default:""
                  in
                  log_status := Some 200;
                  (match rest with
                   | "kiro" :: _ ->
                       handle_kiro_adapter sock ~headers ~body
                         ~provider_name ~group_name ~group ~token
                   | "auggie" :: tail ->
                       handle_auggie_adapter sock ~meth
                         ~rest:tail ~body ~provider_name
                         ~group_name ~group ~token
                   | _ -> ()))
          | Some provider ->
              let rest =
                (* /v2/... normalizes to /v1/... *)
                match rest with
                | "v2" :: tail -> "v1" :: tail
                | rest -> rest
              in
              let rest_path = "/" ^ String.concat "/" rest in
              (* model catalog sources agy may read: gateway
                 discovery /v1/models (trailing slash folds in
                 segment parsing), single-model
                 /v1/models/<id>, and the Code Assist fixture
                 routes original agyCompatibleProxy serves
                 (loadCodeAssist / fetchAvailableModels).
                 Every shape publishes positive token budgets. *)
              let single_model_id =
                match rest with
                | [ "v1"; "models"; id ] | [ "models"; id ]
                  when id <> ""
                       && not (contains_sub id ":") ->
                    Some id
                | _ -> None
              in
              let is_code_assist_models =
                Filename.check_suffix rest_path
                  "fetchAvailableModels"
                || Filename.check_suffix rest_path
                     "loadCodeAssist"
                || Filename.check_suffix rest_path "onboardUser"
              in
              let is_models =
                rest_path = "/v1/models" || rest_path = "/models"
                || single_model_id <> None
                || is_code_assist_models
              in
              let route_suffixes =
                [ "/chat/completions"; "/chat"; "/responses";
                  "/responses/compact"; "/messages";
                  ":generateContent"; ":streamGenerateContent";
                  "/embeddings"; "/images/generations";
                  "/images/edits" ]
              in
              let is_route =
                List.exists
                  (fun suffix ->
                    rest_path = suffix
                    || Filename.check_suffix rest_path suffix)
                  route_suffixes
              in
              (* image endpoints are served by image groups
                 (kind=image / image capabilities) through the
                 same rotation/quota/mapping dispatch; chat
                 routes to an image group stay refused *)
              let is_image_route =
                Filename.check_suffix rest_path
                  "/images/generations"
                || Filename.check_suffix rest_path "/images/edits"
              in
              (* /responses/compact is a raw passthrough in
                 the reference gateway: no Responses request
                 preparation (namespace flattening, tool
                 pairing) and no reply normalization (custom
                 unwrap, namespace restore); model mapping,
                 key rotation and usage logging still apply *)
              let is_compact_route =
                Filename.check_suffix rest_path
                  "/responses/compact"
              in
              if
                is_code_assist_models && meth <> "POST"
              then begin
                (* Code Assist fixture routes are POST-only
                   v1internal methods in the reference shape *)
                log_status := Some 405;
                send_all sock
                  "HTTP/1.1 405 Method Not Allowed\r\nAllow: \
                   POST\r\nContent-Type: \
                   application/json\r\nContent-Length: 0\r\n\
                   Connection: close\r\n\r\n"
              end
              else if
                is_models && not is_code_assist_models
                && meth <> "GET" && meth <> "HEAD"
              then begin
                log_status := Some 405;
                send_all sock
                  "HTTP/1.1 405 Method Not Allowed\r\nAllow: \
                   GET, HEAD\r\nContent-Type: \
                   application/json\r\nContent-Length: 0\r\n\
                   Connection: close\r\n\r\n"
              end
              else if is_route && meth <> "POST" then begin
                log_status := Some 405;
                send_all sock
                  "HTTP/1.1 405 Method Not Allowed\r\nAllow: \
                   POST\r\nContent-Type: \
                   application/json\r\nContent-Length: 0\r\n\
                   Connection: close\r\n\r\n"
              end
              else if (not is_models) && not is_route then
                reply 404
                  (error_body
                     ("cxu gateway: route not allowed: " ^ meth
                      ^ " " ^ rest_path))
              else if is_models then begin
                (* local model list, no upstream spend *)
                let groups =
                  if group_name = "auto" then
                    List.filter
                      (fun group ->
                        group_enabled group
                        && not (group_is_image group)
                        && group_protocol group = "openai")
                      (groups_of provider)
                  else
                    match find_group provider group_name with
                    | Some group -> [ group ]
                    | None -> []
                in
                match groups with
                | [] ->
                    if group_name = "auto" then
                      reply 404
                        (error_body
                           "cxu: no enabled openai group for auto")
                    else
                      reply 404
                        (error_body ("cxu: no group " ^ group_name))
                | [ group ]
                  when group_name <> "auto"
                       && not (group_enabled group) ->
                    reply 409
                      (error_body
                         ("cxu: group disabled"
                          ^
                          match get_string "banReason" group with
                          | Some reason -> " (" ^ reason ^ ")"
                          | None -> ""))
                | groups ->
                    let models =
                      List.concat_map
                        (fun group ->
                          List.map
                            (fun model ->
                              ( group,
                                fst (split_context_variant model) ))
                            (sync_models group))
                        groups
                      |> List.sort_uniq (fun (_, a) (_, b) ->
                             String.compare a b)
                    in
                    (* External CLIs (agy) derive their
                       per-message token budget from the model
                       catalog entry; a bare id/object entry
                       reads as maxMessageTokens=0 and agy
                       refuses to serialize the trajectory.
                       Always publish positive context/output
                       metadata: group contextWindow /
                       modelCapabilities win, unknown models
                       get the reference defaults (272k
                       context, 16k output). *)
                    let model_json (group, model) =
                      let caps =
                        match get "modelCapabilities" group with
                        | Some caps -> get model caps
                        | None -> None
                      in
                      let cap field =
                        Option.bind caps (fun caps ->
                            match get_int field caps with
                            | Some value when value > 0 ->
                                Some value
                            | _ -> None)
                      in
                      let context =
                        match get_int "contextWindow" group with
                        | Some value when value >= 1024 -> value
                        | _ ->
                            Option.value (cap "contextWindow")
                              ~default:272_000
                      in
                      let output =
                        Option.value (cap "maxOutputTokens")
                          ~default:16_000
                      in
                      Json.Object
                        [
                          ("id", Json.String model);
                          ("object", Json.String "model");
                          ("created", num_int 1686935000);
                          ( "owned_by",
                            Json.String (provider_id provider) );
                          ("context_window", num_int context);
                          ("max_context_window", num_int context);
                          ("maxMessageTokens", num_int context);
                          ("max_input_tokens", num_int context);
                          ("contextWindow", num_int context);
                          ("context_length", num_int context);
                          ("max_context_tokens", num_int context);
                          ("maxTokens", num_int context);
                          ("maxOutputTokens", num_int output);
                          ("max_tokens", num_int output);
                          ( "capabilities",
                            Json.Object
                              [ ("tools", Json.Bool true);
                                ("vision", Json.Bool true);
                                ( "reasoningEfforts",
                                  Json.Array
                                    [ Json.String "low";
                                      Json.String "medium";
                                      Json.String "high" ] ) ] );
                          ( "reasoningEfforts",
                            Json.Array
                              [ Json.String "low";
                                Json.String "medium";
                                Json.String "high" ] );
                          ("max_output_tokens", num_int output);
                          ( "limit",
                            Json.Object
                              [
                                ("context", num_int context);
                                ("output", num_int output);
                              ] );
                        ]
                    in
                    let body =
                      if
                        Filename.check_suffix rest_path
                          "onboardUser"
                      then
                        (* onboarding completes immediately:
                           long-running operation already done,
                           carrying the fixture project/tier so
                           the client proceeds to model fetch *)
                        Json.to_string
                          (Json.Object
                             [
                               ( "name",
                                 Json.String
                                   "operations/cxu-relay-onboard" );
                               ("done", Json.Bool true);
                               ( "response",
                                 Json.Object
                                   [
                                     ( "cloudaicompanionProject",
                                       Json.Object
                                         [ ( "id",
                                             Json.String
                                               "cxu-relay" );
                                           ( "name",
                                             Json.String
                                               "cxu-relay" ) ] );
                                     ( "currentTier",
                                       Json.Object
                                         [ ( "id",
                                             Json.String
                                               "free-tier" );
                                           ( "name",
                                             Json.String
                                               "Antigravity" ) ] );
                                   ] );
                             ])
                      else if
                        Filename.check_suffix rest_path
                          "loadCodeAssist"
                      then
                        Json.to_string
                          (Json.Object
                             [
                               ( "currentTier",
                                 Json.Object
                                   [ ("id", Json.String "free-tier");
                                     ( "name",
                                       Json.String "Antigravity" );
                                     ( "description",
                                       Json.String
                                         "Antigravity via cxu relay" )
                                   ] );
                               ( "allowedTiers",
                                 Json.Array
                                   [ Json.Object
                                       [ ( "id",
                                           Json.String "free-tier" );
                                         ( "name",
                                           Json.String "Antigravity" );
                                         ( "description",
                                           Json.String
                                             "Antigravity via cxu \
                                              relay" );
                                         ("isDefault", Json.Bool true);
                                         ( "userDefinedCloudaicompanionProject",
                                           Json.Bool false ) ] ] );
                               ("ineligibleTiers", Json.Array []);
                               ( "cloudaicompanionProject",
                                 Json.String "cxu-relay" );
                               ("gcpManaged", Json.Bool false);
                             ])
                      else if is_code_assist_models then
                        (* original buildModelsResp fixture
                           shape: models map entries carry
                           maxTokens/maxOutputTokens positive
                           (template 1048576/65536), group
                           caps/contextWindow win *)
                        let entry (group, model) =
                          let caps =
                            match get "modelCapabilities" group with
                            | Some caps -> get model caps
                            | None -> None
                          in
                          let cap field =
                            Option.bind caps (fun caps ->
                                match get_int field caps with
                                | Some value when value > 0 ->
                                    Some value
                                | _ -> None)
                          in
                          let context =
                            match
                              get_int "contextWindow" group
                            with
                            | Some value when value >= 1024 ->
                                value
                            | _ ->
                                Option.value
                                  (cap "contextWindow")
                                  ~default:1_048_576
                          in
                          let output =
                            Option.value
                              (cap "maxOutputTokens")
                              ~default:65_536
                          in
                          ( model,
                            Json.Object
                              [
                                ("displayName", Json.String model);
                                ("supportsImages", Json.Bool true);
                                ("supportsThinking", Json.Bool true);
                                ("thinkingBudget", num_int 4000);
                                ("recommended", Json.Bool true);
                                ("maxTokens", num_int context);
                                ( "maxOutputTokens",
                                  num_int output );
                                ( "maxMessageTokens",
                                  num_int context );
                                ( "tokenizerType",
                                  Json.String
                                    "LLAMA_WITH_SPECIAL" );
                                ( "quotaInfo",
                                  Json.Object
                                    [ ( "remainingFraction",
                                        num_float 1.0 );
                                      ("isExhausted", Json.Bool false);
                                      ( "resetTime",
                                        Json.String
                                          (let t =
                                             Unix.gmtime
                                               (Unix.time ()
                                               +. 86400.0)
                                           in
                                           Printf.sprintf
                                             "%04d-%02d-%02dT%02d:%02d:%02d.000Z"
                                             (t.Unix.tm_year + 1900)
                                             (t.Unix.tm_mon + 1)
                                             t.Unix.tm_mday
                                             t.Unix.tm_hour
                                             t.Unix.tm_min t.Unix.tm_sec)
                                      ) ] );
                                ("model", Json.String model);
                                ( "apiProvider",
                                  Json.String
                                    "API_PROVIDER_GOOGLE_GEMINI" );
                                ( "modelProvider",
                                  Json.String
                                    "MODEL_PROVIDER_GOOGLE" );
                              ] )
                        in
                        let ids =
                          List.map snd models
                        in
                        Json.to_string
                          (Json.Object
                             [
                               ( "models",
                                 Json.Object
                                   (List.map entry models) );
                               ( "defaultAgentModelId",
                                 Json.String
                                   (match ids with
                                    | first :: _ -> first
                                    | [] -> "") );
                               ( "agentModelSorts",
                                 Json.Array
                                   [ Json.Object
                                       [ ( "displayName",
                                           Json.String
                                             "Recommended" );
                                         ( "groups",
                                           Json.Array
                                             [ Json.Object
                                                 [ ( "modelIds",
                                                     Json.Array
                                                       (List.map
                                                          (fun id ->
                                                            Json.String
                                                              id)
                                                          ids) )
                                                 ] ] ) ] ] );
                               ( "commandModelIds",
                                 Json.Array
                                   (List.map
                                      (fun id -> Json.String id)
                                      ids) );
                               ( "tabModelIds",
                                 Json.Array
                                   (List.map
                                      (fun id -> Json.String id)
                                      ids) );
                             ])
                      else
                        match single_model_id with
                        | Some id -> (
                            match
                              List.find_opt
                                (fun (_, model) -> model = id)
                                models
                            with
                            | Some entry ->
                                Json.to_string (model_json entry)
                            | None ->
                                (* unknown id still positive:
                                   agy must never derive 0 *)
                                Json.to_string
                                  (model_json
                                     (List.hd groups, id)))
                        | None ->
                            Json.to_string
                              (Json.Object
                                 [
                                   ("object", Json.String "list");
                                   ( "data",
                                     Json.Array
                                       (List.map model_json models)
                                   );
                                 ])
                    in
                    log_status := Some 200;
                    if meth = "HEAD" then
                      send_all sock
                        (Printf.sprintf
                           "HTTP/1.1 200 OK\r\nContent-Type: \
                            application/json\r\nContent-Length: \
                            %d\r\nConnection: close\r\n\r\n"
                           (String.length body))
                    else send_json sock 200 body
              end
              else begin
                let group_opt =
                  if group_name = "auto" then begin
                    let enabled =
                      (* image routes auto-pick image groups;
                         with none configured, keep the text
                         pool so existing image-model-on-text
                         setups keep working *)
                      let image_groups =
                        if is_image_route then
                          List.filter
                            (fun group ->
                              group_enabled group
                              && group_is_image group)
                            (groups_of provider)
                        else []
                      in
                      if image_groups <> [] then image_groups
                      else
                        List.filter
                          (fun group ->
                            group_enabled group
                            && not (group_is_image group)
                            && group_protocol group = "openai")
                          (groups_of provider)
                    in
                    let matching =
                      List.filter
                        (fun group ->
                          model = ""
                          || List.mem model
                               (get_strings "models" group))
                        enabled
                    in
                    let pool =
                      if matching = [] then enabled else matching
                    in
                    match pool with
                    | [] -> None
                    | _ ->
                        let top_priority =
                          List.fold_left
                            (fun acc group ->
                              max acc
                                (Option.value
                                   (get_int "priority" group)
                                   ~default:0))
                            min_int pool
                        in
                        let bucket =
                          List.filter
                            (fun group ->
                              Option.value
                                (get_int "priority" group)
                                ~default:0
                              = top_priority)
                            pool
                        in
                        let total_weight =
                          List.fold_left
                            (fun acc group ->
                              acc
                              + max 1
                                  (Option.value
                                     (get_int "weight" group)
                                     ~default:0))
                            0 bucket
                        in
                        let pick = random_index total_weight in
                        let rec choose acc = function
                          | [] -> List.hd bucket
                          | group :: tail ->
                              let weight =
                                max 1
                                  (Option.value
                                     (get_int "weight" group)
                                     ~default:0)
                              in
                              if pick < acc + weight then group
                              else choose (acc + weight) tail
                        in
                        Some (choose 0 bucket)
                  end
                  else find_group provider group_name
                in
                match group_opt with
                | None ->
                    reply 404
                      (error_body ("cxu: no group " ^ group_name))
                | Some group ->
                    (* total failover budget across keys and the
                       fallback chain: 300s
                       (RELAY_FAILOVER_BUDGET_MS); no attempt
                       count cap *)
                    let budget_exhausted () =
                      Unix.gettimeofday () -. started >= 300.0
                    in
                    let rec dispatch visited provider group =
                      let visited =
                        entry_id provider group :: visited
                      in
                      let fallback () =
                        match
                          fallback_target store provider group
                        with
                        | Some (fb_provider, fb_group)
                          when not
                                 (List.mem
                                    (entry_id fb_provider fb_group)
                                    visited) ->
                            Some (fb_provider, fb_group)
                        | _ -> None
                      in
                      let gate_error status body =
                        (* fallback also covers source-group
                           quota/disabled/rate/image gates *)
                        match fallback () with
                        | Some (fb_provider, fb_group)
                          when not (budget_exhausted ()) ->
                            dispatch visited fb_provider fb_group
                        | _ -> reply status body
                      in
                      if
                        group_is_image group && not is_image_route
                      then
                        gate_error 400
                          (error_body
                             "cxu: image group does not serve chat")
                      else if not (group_enabled group) then
                        gate_error 409
                          (error_body
                             ("cxu: group disabled"
                              ^
                              match get_string "banReason" group with
                              | Some reason -> " (" ^ reason ^ ")"
                              | None -> ""))
                      else if
                        quota_exceeded provider
                        || quota_exceeded group
                      then
                        gate_error 403
                          (error_body_code "cxu: quota exceeded"
                             "QUOTA_EXCEEDED")
                      else if rate_would_limit provider group then
                        gate_error 429
                          (error_body
                             "cxu: request limit reached")
                      else begin
                        let source_provider, source_group =
                          (provider, group)
                        in
                        let provider, group, upstream_model,
                            advanced_used =
                          resolve_mapping store provider group model
                        in
                        let inbound =
                          Option.value (inbound_protocol rest)
                            ~default:(group_protocol source_group)
                        in
                        let target_protocol =
                          effective_protocol provider group
                            upstream_model
                        in
                        (* canonical slice trigger: Anthropic
                           Messages inbound (never
                           count_tokens, which is not a
                           gateway route) to an OpenAI Chat
                           target, no image route, no
                           endpoint override *)
                        let anthropic_to_chat =
                          inbound = "anthropic"
                          && target_protocol = "openai"
                          && not is_image_route
                          && Filename.check_suffix
                               ("/" ^ String.concat "/" rest)
                               "/messages"
                          &&
                          match
                            get_string "endpointPathOverride"
                              group
                          with
                          | Some override -> override = ""
                          | None -> true
                        in
                        (* canonical cross-protocol matrix
                           (reference relayProtocolGateway):
                           inbound Anthropic/Responses/Chat,
                           outbound Anthropic/Responses/Chat/
                           Gemini; Chat inbound to a Responses
                           group translates to Responses
                           upstream (agy/muse chat-wire
                           clients on a responses group);
                           Claude-named models stay native
                           Anthropic regardless of group *)
                        let claude_model =
                          contains_sub
                            (String.lowercase_ascii upstream_model)
                            "claude"
                        in
                        let wire_target =
                          if claude_model && inbound = "anthropic"
                          then "anthropic"
                          else if target_protocol = "mistral" then
                            "openai"
                          else target_protocol
                        in
                        let xproto =
                          (not anthropic_to_chat)
                          && (not is_image_route)
                          && (not is_compact_route)
                          && List.mem inbound
                               [ "anthropic"; "openai-response";
                                 "openai" ]
                          && List.mem wire_target
                               [ "anthropic"; "openai-response";
                                 "openai"; "gemini" ]
                          && wire_target <> inbound
                          &&
                          match
                            get_string "endpointPathOverride"
                              group
                          with
                          | Some override -> override = ""
                          | None -> true
                        in
                        let translating =
                          anthropic_to_chat || xproto
                        in
                        (* advanced mapping target re-checked
                           against every gate the source passed *)
                        let target_gate =
                          if
                            entry_id provider group
                            = entry_id source_provider source_group
                          then None
                          else if
                            group_is_image group
                            && not is_image_route
                          then
                            Some
                              ( 400,
                                error_body
                                  "cxu: advanced mapping target \
                                   is an image group" )
                          else if not (group_enabled group) then
                            Some
                              ( 409,
                                error_body
                                  "cxu: advanced mapping target \
                                   group disabled" )
                          else if
                            quota_exceeded provider
                            || quota_exceeded group
                          then
                            Some
                              ( 403,
                                error_body_code
                                  "cxu: advanced mapping target \
                                   quota exceeded"
                                  "QUOTA_EXCEEDED" )
                          else if rate_would_limit provider group
                          then
                            Some
                              ( 429,
                                error_body
                                  "cxu: advanced mapping target \
                                   request limit reached" )
                          else None
                        in
                        match target_gate with
                        | Some (status, body) ->
                            gate_error status body
                        | None ->
                        if
                          advanced_used && not is_image_route
                          && not translating
                          && target_protocol <> inbound
                        then
                          reply 400
                            (error_body
                               (Printf.sprintf
                                  "cxu: advanced mapping target \
                                   protocol %s does not match \
                                   inbound protocol %s (model %s \
                                   -> %s/%s); refusing to forward \
                                   across protocols"
                                  target_protocol inbound model
                                  (provider_id provider)
                                  (group_id group)))
                        else if
                          (not is_image_route)
                          && not translating
                          && get_string_default
                               "responseProtocolMode" "fixed" group
                             = "model_auto"
                          && target_protocol <> inbound
                        then
                          reply 400
                            (error_body
                               (Printf.sprintf
                                  "cxu: model %s resolves to \
                                   protocol %s under model_auto, \
                                   not inbound protocol %s"
                                  upstream_model target_protocol
                                  inbound))
                        else if
                          (not is_image_route)
                          && not translating
                          && wire_target <> inbound
                          (* cohere native /chat route forwards
                             as-is (opencode cohere provider);
                             mistral speaks the chat-completions
                             wire format; same for its SDK *)
                          && inbound <> "cohere"
                          && not
                               (inbound = "openai"
                               && target_protocol = "mistral")
                          && (match
                                get_string
                                  "endpointPathOverride" group
                              with
                              | Some override -> override = ""
                              | None -> true)
                        then
                          (* cross-protocol translation only
                             where the original has it
                             (anthropic -> chat above); never
                             forward a mismatched wire format
                             upstream pretending it works *)
                          reply 400
                            (error_body
                               (Printf.sprintf
                                  "cxu: inbound protocol %s does not match group protocol %s (%s/%s); export a client matching the group protocol, or set the group Response protocol to %s"
                                  inbound target_protocol
                                  (provider_id provider)
                                  (group_id group) inbound))
                        else if
                          (match
                             catalog_model provider upstream_model
                           with
                           | Some entry ->
                               let supported =
                                 get_strings
                                   "supported_endpoint_types" entry
                               in
                               if is_image_route then
                                 (* catalog image models list
                                    openaiImages/openaiImageEdits
                                    instead of a chat protocol *)
                                 supported <> []
                                 && not
                                      (List.mem "openaiImages"
                                         supported
                                      || List.mem
                                           "openaiImageEdits"
                                           supported
                                      || List.mem
                                           "geminiChatCompletions"
                                           supported
                                      || List.mem
                                           "geminiGenerateContent"
                                           supported
                                      || List.mem
                                           "deepkeyAsyncVideos"
                                           supported
                                      || List.mem inbound supported)
                               else if translating then
                                 (* translating: the catalog
                                    must support the target
                                    protocol, not the inbound
                                    one (modelSupportsProtocol);
                                    no catalog entry at all
                                    passes, as in the
                                    reference *)
                                 supported <> []
                                 && not
                                      (List.mem wire_target
                                         supported)
                               else
                                 not (List.mem inbound supported)
                           | None -> false)
                        then
                          reply 400
                            (error_body
                               (Printf.sprintf
                                  "cxu: model %s does not support \
                                   group protocol %s"
                                  upstream_model
                                  (if translating then
                                     wire_target
                                   else inbound)))
                        else begin
                          let body =
                            if
                              upstream_model <> model && model <> ""
                            then rewrite_model body upstream_model
                            else body
                          in
                          let body, tool_compatibility =
                            if
                              inbound = "openai-response"
                              && not is_compact_route
                              && not xproto
                            then normalize_responses_body body
                            else
                              ( body,
                                empty_relay_tool_compatibility )
                          in
                          let base = group_base_url provider group in
                          let rest_path =
                            let path =
                              "/"
                              ^ String.concat "/"
                                  (List.map encode_path_segment
                                     rest)
                            in
                            if
                              Filename.check_suffix base "/v1"
                              && String.length path >= 4
                              && String.sub path 0 4 = "/v1/"
                            then
                              String.sub path 3
                                (String.length path - 3)
                            else if
                              (* web default endpoints are
                                 /v1/messages etc. (joinRelayEndpoint
                                 dedups a trailing /v1): a base
                                 without a version segment must
                                 gain /v1, exactly like fetch
                                 models does -- otherwise fetch
                                 succeeds and chat 404s *)
                              (not (has_version_segment base))
                              && List.mem path
                                   [ "/messages";
                                     "/chat/completions";
                                     "/responses";
                                     "/responses/compact";
                                     "/embeddings";
                                     "/images/generations";
                                     "/images/edits" ]
                            then "/v1" ^ path
                            else path
                          in
                          let query = filter_query query in
                          let url =
                            (match
                               get_string "endpointPathOverride"
                                 group
                             with
                             | Some override when override <> "" ->
                                 join_relay_endpoint base
                                   (expand_endpoint_template override
                                      upstream_model)
                             | _ when inbound = "gemini" ->
                                 (* web default endpoint is
                                    /v1beta/models/{model}:generateContent
                                    (stream: ...:streamGenerateContent?alt=sse).
                                    opencode's google protocol
                                    appends /models/<model>:...
                                    to the gateway baseURL, so a
                                    verbatim base ^ rest_path
                                    drops /v1beta when the relay
                                    base has no version segment
                                    (fetch models adds it, chat
                                    404s) and keeps a wrong /v1
                                    when the base is deepkey-style
                                    .../v1. Canonicalize through
                                    join_relay_endpoint, which
                                    dedups /v1 and /v1beta bases;
                                    a trailing /openai (the
                                    OpenAI-compat Gemini base) is
                                    not part of the native path.
                                    The path model is the mapped
                                    upstream model. *)
                                 let action =
                                   if
                                     Filename.check_suffix
                                       rest_path
                                       ":streamGenerateContent"
                                   then "streamGenerateContent"
                                   else "generateContent"
                                 in
                                 let base =
                                   let base =
                                     strip_trailing_slash
                                       (String.trim base)
                                   in
                                   if
                                     Filename.check_suffix base
                                       "/openai"
                                   then
                                     String.sub base 0
                                       (String.length base - 7)
                                   else base
                                 in
                                 join_relay_endpoint base
                                   ("/v1beta/models/"
                                    ^ uri_encode_component
                                        upstream_model
                                    ^ ":" ^ action)
                             | _ -> base ^ rest_path)
                            ^ (if query = "" then ""
                               else "?" ^ query)
                          in
                          (* Image translation replaces
                             url+body for /images/generations
                             (never /images/edits, never with an
                             explicit endpoint override); the
                             response is buffered and normalized
                             in try_keys below *)
                          let image_translation =
                            if
                              is_image_route
                              && Filename.check_suffix rest_path
                                   "/images/generations"
                              && (match
                                    get_string
                                      "endpointPathOverride" group
                                  with
                                  | Some override ->
                                      override = ""
                                  | None -> true)
                            then
                              image_translation provider
                                upstream_model base body
                            else None
                          in
                          let url, body =
                            match image_translation with
                            | Some (translated_url, translated_body, _)
                              ->
                                (translated_url, translated_body)
                            | None -> (url, body)
                          in
                          (* Anthropic -> Chat translation
                             replaces url+body the same way;
                             the reply is translated back in
                             try_keys below. An unparseable
                             body forwards as-is to the chat
                             endpoint. *)
                          let a2c_translation =
                            if anthropic_to_chat then
                              a2c_translate_request body
                                upstream_model
                            else None
                          in
                          let a2c_stream_requested =
                            match a2c_translation with
                            | Some (_, _, stream) -> stream
                            | None -> false
                          in
                          let a2c_tool_names =
                            match a2c_translation with
                            | Some (_, tool_names, _) ->
                                tool_names
                            | None -> []
                          in
                          let url, body =
                            if anthropic_to_chat then
                              ( base
                                ^ (if
                                     Filename.check_suffix base
                                       "/v1"
                                   then "/chat/completions"
                                   else "/v1/chat/completions")
                                ^ (if query = "" then ""
                                   else "?" ^ query),
                                match a2c_translation with
                                | Some (translated_body, _, _) ->
                                    translated_body
                                | None -> body )
                            else (url, body)
                          in
                          (* generic canonical translation for
                             every other mismatched pair *)
                          let xp_translation =
                            if xproto then
                              xp_translate_request inbound
                                wire_target body upstream_model
                            else None
                          in
                          let a2c_stream_requested =
                            a2c_stream_requested
                            ||
                            match xp_translation with
                            | Some (_, _, stream) -> stream
                            | None -> false
                          in
                          let a2c_tool_names =
                            match xp_translation with
                            | Some (_, tool_names, _) -> tool_names
                            | None -> a2c_tool_names
                          in
                          let url, body =
                            if xproto then
                              let path =
                                match wire_target with
                                | "anthropic" -> "/messages"
                                | "openai-response" ->
                                    "/responses"
                                | "gemini" -> ""
                                | _ -> "/chat/completions"
                              in
                              let url =
                                if wire_target = "gemini" then
                                  let action =
                                    if a2c_stream_requested then
                                      "streamGenerateContent?alt=sse"
                                    else "generateContent"
                                  in
                                  let base =
                                    let base =
                                      strip_trailing_slash
                                        (String.trim base)
                                    in
                                    if
                                      Filename.check_suffix base
                                        "/openai"
                                    then
                                      String.sub base 0
                                        (String.length base - 7)
                                    else base
                                  in
                                  join_relay_endpoint base
                                    ("/v1beta/models/"
                                    ^ uri_encode_component
                                        upstream_model
                                    ^ ":" ^ action)
                                else
                                  base
                                  ^ (if
                                       Filename.check_suffix base
                                         "/v1"
                                     then path
                                     else "/v1" ^ path)
                                  ^ (if query = "" then ""
                                     else "?" ^ query)
                              in
                              ( url,
                                match xp_translation with
                                | Some (translated_body, _, _) ->
                                    translated_body
                                | None -> body )
                            else (url, body)
                          in
                          let pass_headers =
                            inbound_pass_headers headers
                          in
                          let pass_headers =
                            if
                              get_bool "claudeCodeHeadersEnabled"
                                group
                              = Some true
                              && group_protocol group = "anthropic"
                            then
                              let beta =
                                match
                                  header_value pass_headers
                                    "anthropic-beta"
                                with
                                | Some existing
                                  when not
                                         (contains_sub existing
                                            "claude-code-20250219") ->
                                    existing
                                    ^ ",claude-code-20250219"
                                | Some existing -> existing
                                | None -> "claude-code-20250219"
                              in
                              [
                                ( "User-Agent",
                                  "claude-cli/"
                                  ^ get_string_default
                                      "claudeCodeVersion" "2.1.223"
                                      group
                                  ^ " (external, cli)" );
                                ("X-App", "cli");
                                ("Anthropic-Beta", beta);
                              ]
                              @ List.filter
                                  (fun (name, _) ->
                                    not
                                      (List.mem
                                         (String.lowercase_ascii
                                            name)
                                         [ "user-agent"; "x-app";
                                           "anthropic-beta" ]))
                                  pass_headers
                            else pass_headers
                          in
                          let attempts_list =
                            match explicit_key with
                            | Some key -> [ key ]
                            | None -> (
                            match key_attempts provider group with
                            | [] -> (
                                match
                                  local_token_missing provider group
                                with
                                | Some _ -> []
                                | None ->
                                    if is_free_group provider group
                                    then [ "" ]
                                    else [])
                            | attempts -> attempts)
                          in
                          if attempts_list = [] then
                            reply 400
                              (error_body
                                 (match
                                    local_token_missing provider
                                      group
                                  with
                                  | Some message -> message
                                  | None ->
                                      Printf.sprintf
                                        "cxu: Relay provider and \
                                         group have no upstream \
                                         credential (%s/%s); add a \
                                         key or set authType=none"
                                        (provider_id provider)
                                        (group_id group)))
                          else begin
                            (* dispatched: now the rate window
                               is consumed, on the final target *)
                            rate_consume provider group;
                            log_provider := provider_id provider;
                            log_group := group_id group;
                            log_ratio :=
                              Option.value
                                (get_float "groupRatio" group)
                                ~default:1.0;
                            let is_free =
                              is_free_group provider group
                            in
                            let rec try_keys free_retries = function
                              | [] ->
                                  reply 502
                                    (error_body
                                       "cxu: all keys failed \
                                        upstream")
                              | key :: remaining ->
                                  if budget_exhausted () then
                                    reply 502
                                      (error_body
                                         "cxu: Relay key failover \
                                          budget exhausted")
                                  else begin
                                    incr attempts;
                                    log_key := key;
                                    let auth, query_key =
                                      auth_headers provider group key
                                    in
                                    let auth =
                                      if
                                        wire_target = "anthropic"
                                        && group_protocol group
                                           <> "anthropic"
                                        && key <> ""
                                      then
                                        auth
                                        @ [ ("x-api-key", key);
                                            ( "anthropic-version",
                                              "2023-06-01" ) ]
                                      else auth
                                    in
                                    (* translated image
                                       calls always carry Bearer
                                       (plus X-Goog-Api-Key for
                                       generateContent), as in
                                       the reference; authType=none
                                       still sends nothing *)
                                    let auth =
                                      match image_translation with
                                      | Some (_, _, protocol)
                                        when key <> ""
                                             && get_string_default
                                                  "authType" "inherit"
                                                  group
                                                <> "none" ->
                                          auth
                                          @ [ ( "Authorization",
                                                "Bearer " ^ key ) ]
                                          @
                                          if
                                            protocol
                                            = "geminiGenerateContent"
                                          then
                                            [ ("X-Goog-Api-Key", key) ]
                                          else []
                                      | _ -> auth
                                    in
                                    let upstream_headers =
                                      dedup_headers
                                        (pass_headers @ auth)
                                    in
                                    let submit_url = url in
                                    let url =
                                      match query_key with
                                      | Some query_key ->
                                          url
                                          ^ (if String.contains url '?'
                                             then "&key="
                                             else "?key=")
                                          ^ uri_encode_component
                                              query_key
                                      | None -> url
                                    in
                                    match
                                      try
                                        Ok
                                          (upstream_attempt ~timeout:0 ~meth
                                             ~url
                                             ~headers:upstream_headers
                                             ~body)
                                      with
                                      | End_of_file ->
                                          Error "upstream closed"
                                      | Upstream_error message ->
                                          Error message
                                      | Unix.Unix_error
                                          (error, _, _) ->
                                          Error
                                            (Unix.error_message
                                               error)
                                    with
                                    | Error message ->
                                        if remaining <> [] then
                                          try_keys 0 remaining
                                        else begin
                                          match fallback () with
                                          | Some
                                              (fb_provider, fb_group)
                                            when not
                                                   (budget_exhausted
                                                      ()) ->
                                              dispatch visited
                                                fb_provider fb_group
                                          | _ ->
                                              reply 502
                                                (error_body
                                                   ("cxu upstream: "
                                                    ^ message))
                                        end
                                    | Ok up ->
                                        let status = up.status in
                                        if
                                          is_free
                                          && List.mem status
                                               [ 429; 502; 503; 504 ]
                                          && free_retries < 3
                                          && not (budget_exhausted ())
                                        then begin
                                          let delay =
                                            free_retry_delay
                                              up.headers free_retries
                                          in
                                          close_upstream up;
                                          Unix.sleepf delay;
                                          try_keys (free_retries + 1)
                                            (key :: remaining)
                                        end
                                        else if
                                          status >= 400
                                          && remaining <> []
                                          && not (budget_exhausted ())
                                        then begin
                                          close_upstream up;
                                          try_keys 0 remaining
                                        end
                                        else if
                                          status >= 400
                                          && explicit_key = None
                                          && fallback () <> None
                                          && not (budget_exhausted ())
                                        then begin
                                          close_upstream up;
                                          auto_ban provider group
                                            status;
                                          match fallback () with
                                          | Some
                                              (fb_provider, fb_group)
                                            ->
                                              dispatch visited
                                                fb_provider fb_group
                                          | None -> ()
                                        end
                                        else begin
                                          (* an explicit
                                             /connect key failing
                                             must not ban the
                                             configured pool *)
                                          if explicit_key = None then
                                            auto_ban provider group
                                              status;
                                          let mapped_status =
                                            match
                                              get "statusCodeMapping"
                                                group
                                            with
                                            | Some (Json.Array rules)
                                              ->
                                                List.find_map
                                                  (fun rule ->
                                                    if
                                                      get_int "from" rule
                                                      = Some status
                                                    then
                                                      match
                                                        get_int "to"
                                                          rule
                                                      with
                                                      | Some to_
                                                        when to_ >= 200
                                                             && to_
                                                                <= 599
                                                        ->
                                                          Some to_
                                                      | _ -> None
                                                    else None)
                                                  rules
                                                |> Option.value
                                                     ~default:status
                                            | _ -> status
                                          in
                                          let out_headers =
                                            response_pass_headers
                                              up.headers
                                          in
                                          let header_text =
                                            String.concat ""
                                              (List.map
                                                 (fun (name, value) ->
                                                   name ^ ": " ^ value
                                                   ^ "\r\n")
                                                 out_headers)
                                          in
                                          let no_body =
                                            meth = "HEAD"
                                            || mapped_status = 204
                                            || mapped_status = 304
                                            || (mapped_status >= 100
                                                && mapped_status < 200)
                                          in
                                          if no_body then begin
                                            let framing =
                                              if meth = "HEAD" then
                                                match
                                                  header_value
                                                    up.headers
                                                    "content-length"
                                                with
                                                | Some length ->
                                                    "Content-Length: "
                                                    ^ String.trim
                                                        length
                                                    ^ "\r\n"
                                                | None -> ""
                                              else if mapped_status = 204
                                              then
                                                "Content-Length: 0\r\n"
                                              else ""
                                            in
                                            send_all sock
                                              (Printf.sprintf
                                                 "HTTP/1.1 %d \
                                                  Status\r\n%s%s\
                                                  Connection: \
                                                  close\r\n\r\n"
                                                 mapped_status
                                                 header_text framing);
                                            close_upstream up;
                                            log_status := Some status
                                          end
                                          else if
                                            image_translation <> None
                                            && status >= 200
                                            && status < 300
                                          then begin
                                            (* translated image
                                               success: buffer and
                                               normalize to the
                                               OpenAI images shape
                                               (async-video polls
                                               the task first);
                                               submit errors keep
                                               streaming through
                                               untouched so
                                               rotation/fallback and
                                               status mapping behave
                                               as on every route *)
                                            let raw =
                                              buffer_upstream_body up
                                            in
                                            close_upstream up;
                                            let out_status, out_body =
                                              match image_translation with
                                              | Some
                                                  ( _,
                                                    _,
                                                    "deepkeyAsyncVideos"
                                                  ) ->
                                                  async_image_result
                                                    ~submit_url
                                                    ~headers:
                                                      upstream_headers
                                                    ~query_key
                                                    ~submit_status:status
                                                    raw
                                              | _ ->
                                                  ( mapped_status,
                                                    Option.value
                                                      (normalize_gemini_image_body
                                                         raw)
                                                      ~default:raw )
                                            in
                                            let out_headers =
                                              List.filter
                                                (fun (name, _) ->
                                                  String.lowercase_ascii
                                                    name
                                                  <> "content-type")
                                                out_headers
                                            in
                                            let header_text =
                                              String.concat ""
                                                (List.map
                                                   (fun (name, value) ->
                                                     name ^ ": " ^ value
                                                     ^ "\r\n")
                                                   out_headers)
                                            in
                                            send_all sock
                                              (Printf.sprintf
                                                 "HTTP/1.1 %d \
                                                  Status\r\n%sContent-Type: \
                                                  application/json\r\nContent-Length: \
                                                  %d\r\nConnection: \
                                                  close\r\n\r\n%s"
                                                 out_status header_text
                                                 (String.length
                                                    out_body)
                                                 out_body);
                                            log_status :=
                                              Some
                                                (match
                                                   image_translation
                                                 with
                                                 | Some
                                                     ( _,
                                                       _,
                                                       "deepkeyAsyncVideos"
                                                     ) ->
                                                     out_status
                                                 | _ -> status);
                                            (match usage_of_body raw with
                                             | Some usage ->
                                                 log_usage :=
                                                   Some usage;
                                                 log_cost :=
                                                   record_usage
                                                     provider group
                                                     upstream_model
                                                     usage
                                             | None -> ())
                                          end
                                          else if
                                            translating
                                            && not a2c_stream_requested
                                            && status >= 200
                                            && status < 300
                                          then begin
                                            (* Anthropic -> Chat
                                               non-stream success:
                                               buffer and translate
                                               the chat JSON back to
                                               an Anthropic message;
                                               error statuses keep
                                               streaming through
                                               untouched above, and
                                               usage is read from
                                               the raw chat body so
                                               cache tokens are not
                                               double-counted *)
                                            let raw =
                                              buffer_upstream_body up
                                            in
                                            close_upstream up;
                                            let out_body =
                                              Option.value
                                                (if anthropic_to_chat
                                                 then
                                                   a2c_translate_response
                                                     raw
                                                     upstream_model
                                                     a2c_tool_names
                                                 else
                                                   xp_translate_response
                                                     wire_target inbound
                                                     raw
                                                     upstream_model
                                                     a2c_tool_names)
                                                ~default:raw
                                            in
                                            let out_headers =
                                              List.filter
                                                (fun (name, _) ->
                                                  String.lowercase_ascii
                                                    name
                                                  <> "content-type")
                                                out_headers
                                            in
                                            let header_text =
                                              String.concat ""
                                                (List.map
                                                   (fun (name, value) ->
                                                     name ^ ": " ^ value
                                                     ^ "\r\n")
                                                   out_headers)
                                            in
                                            send_all sock
                                              (Printf.sprintf
                                                 "HTTP/1.1 %d \
                                                  Status\r\n%sContent-Type: \
                                                  application/json\r\nContent-Length: \
                                                  %d\r\nConnection: \
                                                  close\r\n\r\n%s"
                                                 mapped_status
                                                 header_text
                                                 (String.length
                                                    out_body)
                                                 out_body);
                                            log_status := Some status;
                                            (match usage_of_body raw with
                                             | Some usage ->
                                                 log_usage :=
                                                   Some usage;
                                                 log_cost :=
                                                   record_usage
                                                     provider group
                                                     upstream_model
                                                     usage
                                             | None -> ())
                                          end
                                          else if
                                            inbound
                                            = "openai-response"
                                            && not is_compact_route
                                            && status >= 200
                                            && status < 300
                                            && contains_sub
                                                 (String.lowercase_ascii
                                                    (Option.value
                                                       (header_value
                                                          up.headers
                                                          "content-type")
                                                       ~default:""))
                                                 "application/json"
                                          then begin
                                            (* Responses JSON
                                               success: buffer so
                                               wrapped custom-tool
                                               inputs can be
                                               unwrapped and tool
                                               namespaces restored
                                               (normalizeRelayResponsePayload);
                                               SSE successes take
                                               the streaming branch
                                               below with per-line
                                               normalization, errors
                                               stream through
                                               untouched *)
                                            let raw =
                                              buffer_upstream_body up
                                            in
                                            close_upstream up;
                                            let out_body =
                                              normalize_custom_tool_body
                                                tool_compatibility
                                                raw
                                            in
                                            send_all sock
                                              (Printf.sprintf
                                                 "HTTP/1.1 %d \
                                                  Status\r\n%sContent-Length: \
                                                  %d\r\nConnection: \
                                                  close\r\n\r\n%s"
                                                 mapped_status
                                                 header_text
                                                 (String.length
                                                    out_body)
                                                 out_body);
                                            log_status := Some status;
                                            (match usage_of_body raw with
                                             | Some usage ->
                                                 log_usage :=
                                                   Some usage;
                                                 log_cost :=
                                                   record_usage
                                                     provider group
                                                     upstream_model
                                                     usage
                                             | None -> ())
                                          end
                                          else begin
                                            (* Anthropic -> Chat
                                               stream success: chat
                                               SSE is translated to
                                               Anthropic SSE below;
                                               error statuses pass
                                               through untouched *)
                                            let a2c_stream_mode =
                                              translating
                                              && a2c_stream_requested
                                              && status >= 200
                                              && status < 300
                                            in
                                            let header_text =
                                              if a2c_stream_mode then
                                                String.concat ""
                                                  (List.map
                                                     (fun (name, value) ->
                                                       name ^ ": "
                                                       ^ value ^ "\r\n")
                                                     (List.filter
                                                        (fun (name, _) ->
                                                          let lower =
                                                            String.lowercase_ascii
                                                              name
                                                          in
                                                          lower
                                                          <> "content-type"
                                                          && lower
                                                             <> "cache-control")
                                                        out_headers))
                                                ^ "Content-Type: \
                                                   text/event-stream; \
                                                   charset=utf-8\r\n\
                                                   Cache-Control: \
                                                   no-cache\r\n"
                                              else header_text
                                            in
                                            send_all sock
                                              (Printf.sprintf
                                                 "HTTP/1.1 %d \
                                                  Status\r\n%s\
                                                  Transfer-Encoding: \
                                                  chunked\r\n\
                                                  Connection: \
                                                  close\r\n\r\n"
                                                 mapped_status
                                                 header_text);
                                            let tail =
                                              Buffer.create 8192
                                            in
                                            let chunk =
                                              Bytes.create 16384
                                            in
                                            (* Responses SSE
                                               success: unwrap
                                               custom-tool inputs
                                               and restore tool
                                               namespaces per
                                               data: line, buffering
                                               partial lines across
                                               chunk boundaries;
                                               every other stream
                                               passes through
                                               byte-exact *)
                                            let sse_unwrap =
                                              inbound
                                              = "openai-response"
                                              && not xproto
                                              && not is_compact_route
                                              && status >= 200
                                              && status < 300
                                              && contains_sub
                                                   (String.lowercase_ascii
                                                      (Option.value
                                                         (header_value
                                                            up.headers
                                                            "content-type")
                                                         ~default:""))
                                                   "text/event-stream"
                                            in
                                            (* Any SSE success
                                               stream is also
                                               tracked for tool
                                               arguments left
                                               open at EOF
                                               (incomplete
                                               function-call
                                               arguments); lines
                                               still pass through
                                               byte-exact outside
                                               the Responses
                                               normalization *)
                                            let track_sse =
                                              a2c_stream_mode
                                              || ((not is_compact_route)
                                                  && status >= 200
                                                  && status < 300
                                                  && contains_sub
                                                       (String.lowercase_ascii
                                                          (Option.value
                                                             (header_value
                                                                up.headers
                                                                "content-type")
                                                             ~default:""))
                                                       "text/event-stream")
                                            in
                                            let a2c_state =
                                              if
                                                a2c_stream_mode
                                                && anthropic_to_chat
                                              then
                                                Some
                                                  (a2c_stream_create
                                                     upstream_model
                                                     a2c_tool_names)
                                              else None
                                            in
                                            let xp_state =
                                              if
                                                a2c_stream_mode
                                                && xproto
                                              then
                                                Some
                                                  (xp_stream_create
                                                     inbound wire_target
                                                     upstream_model
                                                     a2c_tool_names)
                                              else None
                                            in
                                            let open_tool_items =
                                              ref []
                                            in
                                            let stream_terminal =
                                              ref false
                                            in
                                            let stream_stalled =
                                              ref false
                                            in
                                            let pending = ref "" in
                                            let emit_text text =
                                              if text <> "" then begin
                                                send_all sock
                                                  (Printf.sprintf
                                                     "%x\r\n"
                                                     (String.length
                                                        text));
                                                send_all sock text;
                                                send_all sock "\r\n"
                                              end
                                            in
                                            (match a2c_state with
                                             | Some (_, start) ->
                                                 emit_text start
                                             | None -> ());
                                            (match xp_state with
                                             | Some (_, start) ->
                                                 emit_text start
                                             | None -> ());
                                            (try
                                               while true do
                                                 let count =
                                                   read_upstream up
                                                     chunk 0 16384
                                                 in
                                                 if count = 0 then
                                                   raise End_of_file;
                                                 Buffer.add_subbytes
                                                   tail chunk 0 count;
                                                 if
                                                   Buffer.length tail
                                                   > 1048576
                                                 then begin
                                                   let text =
                                                     Buffer.contents
                                                       tail
                                                   in
                                                   Buffer.clear tail;
                                                   Buffer.add_string
                                                     tail
                                                     (String.sub text
                                                        (String.length
                                                           text
                                                         - 524288)
                                                        524288)
                                                 end;
                                                 if track_sse then begin
                                                   pending :=
                                                     !pending
                                                     ^ Bytes.sub_string
                                                         chunk 0 count;
                                                   let rec drain () =
                                                     match
                                                       String.index_opt
                                                         !pending '\n'
                                                     with
                                                     | None -> ()
                                                     | Some index ->
                                                         let line =
                                                           String.sub
                                                             !pending 0
                                                             index
                                                         in
                                                         pending :=
                                                           String.sub
                                                             !pending
                                                             (index + 1)
                                                             (String.length
                                                                !pending
                                                              - index
                                                              - 1);
                                                         track_tool_stream_line
                                                           open_tool_items
                                                           stream_terminal
                                                           line;
                                                         (match
                                                            (a2c_state,
                                                             xp_state)
                                                          with
                                                          | Some
                                                              (state, _),
                                                            _ ->
                                                              emit_text
                                                                (a2c_stream_feed_line
                                                                   state
                                                                   line)
                                                          | None,
                                                            Some
                                                              (state, _)
                                                            ->
                                                              emit_text
                                                                (xp_stream_feed_line
                                                                   state
                                                                   line)
                                                          | None, None ->
                                                              emit_text
                                                                ((if
                                                                    sse_unwrap
                                                                  then
                                                                    normalize_custom_tool_sse_line
                                                                      tool_compatibility
                                                                      line
                                                                  else
                                                                    line)
                                                                ^ "\n"));
                                                         drain ()
                                                   in
                                                   drain ()
                                                 end
                                                 else begin
                                                   send_all sock
                                                     (Printf.sprintf
                                                        "%x\r\n" count);
                                                   (* write_all, not a
                                                      single write: a
                                                      partial write
                                                      desyncs chunk
                                                      framing and the
                                                      client waits
                                                      forever *)
                                                   write_all_bytes sock
                                                     chunk 0 count;
                                                   send_all sock "\r\n"
                                                 end
                                               done
                                             with
                                             | End_of_file -> ()
                                             | Upstream_error _ ->
                                                 (* stalled relay:
                                                    abort below
                                                    without the
                                                    clean terminal
                                                    chunk, so the
                                                    client sees a
                                                    truncated stream
                                                    instead of
                                                    hanging or a
                                                    fake success *)
                                                 stream_stalled :=
                                                   true);
                                            if
                                              track_sse
                                              && !pending <> ""
                                            then begin
                                              track_tool_stream_line
                                                open_tool_items
                                                stream_terminal
                                                !pending;
                                              match
                                                (a2c_state, xp_state)
                                              with
                                              | Some (state, _), _ ->
                                                  emit_text
                                                    (a2c_stream_feed_line
                                                       state !pending)
                                              | None, Some (state, _) ->
                                                  emit_text
                                                    (xp_stream_feed_line
                                                       state !pending)
                                              | None, None ->
                                                  emit_text
                                                    (if sse_unwrap then
                                                       normalize_custom_tool_sse_line
                                                         tool_compatibility
                                                         !pending
                                                     else !pending)
                                            end;
                                            (match
                                               (a2c_state, xp_state)
                                             with
                                             | None, Some (state, _) ->
                                                 if
                                                   !open_tool_items
                                                   <> []
                                                   && not
                                                        !stream_terminal
                                                 then begin
                                                   emit_text
                                                     (xp_stream_flush_frame
                                                        state);
                                                   if
                                                     not
                                                       (xp_stream_failed
                                                          state)
                                                   then
                                                     emit_text
                                                       (incomplete_tool_arguments_event
                                                          inbound)
                                                 end
                                                 else
                                                   emit_text
                                                     (xp_stream_finish
                                                        state)
                                             | Some (state, _), _ ->
                                                 (* incomplete
                                                    tool arguments:
                                                    surface the
                                                    error event
                                                    instead of a
                                                    clean translated
                                                    close *)
                                                 if
                                                   !open_tool_items
                                                   <> []
                                                   && not
                                                        !stream_terminal
                                                 then begin
                                                   emit_text
                                                     (a2c_stream_flush_frame
                                                        state);
                                                   if
                                                     not
                                                       (a2c_stream_failed
                                                          state)
                                                   then
                                                     emit_text
                                                       (incomplete_tool_arguments_event
                                                          inbound)
                                                 end
                                                 else
                                                   emit_text
                                                     (a2c_stream_finish
                                                        state)
                                             | None, None ->
                                                 if
                                                   track_sse
                                                   && !open_tool_items
                                                      <> []
                                                   && not
                                                        !stream_terminal
                                                 then
                                                   emit_text
                                                     (incomplete_tool_arguments_event
                                                        inbound));
                                            close_upstream up;
                                            if !stream_stalled then
                                              log_status := Some 502
                                            else begin
                                              send_all sock
                                                "0\r\n\r\n";
                                              log_status :=
                                                Some status
                                            end;
                                            (* error responses are
                                               never billed *)
                                            if
                                              (not !stream_stalled)
                                              && status >= 200
                                              && status < 300
                                            then begin
                                              match
                                                usage_of_body
                                                  (Buffer.contents
                                                     tail)
                                              with
                                              | Some usage ->
                                                  log_usage :=
                                                    Some usage;
                                                  log_cost :=
                                                    record_usage
                                                      provider group
                                                      upstream_model
                                                      usage
                                              | None -> ()
                                            end
                                          end
                                        end
                                  end
                            in
                            try_keys 0 attempts_list
                          end
                        end
                      end
                    in
                    dispatch [] provider group
              end)
   | _ -> reply 404 (error_body "cxu gateway: bad path"));
  match !log_status with
  | Some status ->
      log_request ~provider_id:!log_provider ~group_id:!log_group
        ~model ~key:!log_key ~status ~started ~ratio:!log_ratio
        ~attempts:!attempts ?usage:!log_usage ?cost:!log_cost ()
  | None -> ()

let handle_connection sock =
  try
    Unix.setsockopt_float sock Unix.SO_RCVTIMEO 30.0;
    Unix.setsockopt_float sock Unix.SO_SNDTIMEO 30.0;
    let head, rest = read_until sock "\r\n\r\n" in
    let lines = String.split_on_char '\n' head in
    match lines with
    | request_line :: header_lines ->
        let parts =
          String.split_on_char ' ' (String.trim request_line)
        in
        (match parts with
         | meth :: target :: _ ->
             let path, query =
               match String.index_opt target '?' with
               | Some index ->
                   ( String.sub target 0 index,
                     String.sub target (index + 1)
                       (String.length target - index - 1) )
               | None -> (target, "")
             in
             let headers =
               parse_headers (List.map String.trim header_lines)
             in
             if path = "/muse-code/models" && meth = "GET" then begin
               (* Meta Muse CLI resolves model metadata from
                  the fixed catalog URL <origin>/muse-code/models
                  (the --base-url path prefix is NOT included),
                  original index.ts. Serve the union of all
                  enabled text-group models so relay models
                  validate; routing still happens per group at
                  the relay-gateway /v1/responses URL. The
                  gateway binds 127.0.0.1 only, which is the
                  original's loopback-only trust model. *)
               let ids =
                 try
                   let store = load_store () in
                   providers_of store
                   |> List.filter (fun provider ->
                          not (provider_trashed provider))
                   |> List.concat_map (fun provider ->
                          groups_of provider
                          |> List.filter (fun group ->
                                 group_enabled group
                                 && not (group_is_image group))
                          |> List.concat_map sync_models)
                   |> List.map (fun model ->
                          fst
                            (split_context_variant
                               (String.trim model)))
                   |> List.filter (fun id -> id <> "")
                   |> dedup_strings
                   |> List.sort String.compare
                 with Failure _ -> []
               in
               send_json sock 200
                 (Json.to_string
                    (Json.Object
                       [ ("object", Json.String "list");
                         ( "data",
                           Json.Array
                             (List.map
                                (fun id ->
                                  Json.Object
                                    [ ("id", Json.String id);
                                      ( "object",
                                        Json.String "model" );
                                      ("created", num_int 1686935000);
                                      ( "owned_by",
                                        Json.String "codex-ultra" );
                                      ("context_window", num_int 272000);
                                      ("max_context_window", num_int 272000);
                                      ("maxMessageTokens", num_int 272000);
                                      ("max_input_tokens", num_int 272000);
                                      ("contextWindow", num_int 272000);
                                      ("maxTokens", num_int 272000);
                                      ("maxOutputTokens", num_int 16000);
                                      ("max_tokens", num_int 16000);
                                      ("max_output_tokens", num_int 16000);
                                      ( "limit",
                                        Json.Object
                                          [ ("context", num_int 272000);
                                            ("output", num_int 16000) ] )
                                    ])
                                ids) ) ]))
             end
             else if path = "/cxu-replay" then begin
               (* health is authenticated like every other
                  route when a gateway token exists *)
               let authorized =
                 match
                   try gateway_token (load_store ())
                   with Failure _ -> None
                 with
                 | None | Some "" -> true
                 | Some token ->
                     List.exists
                       (fun (name, value) ->
                         let name = String.lowercase_ascii name in
                         let value = String.trim value in
                         (name = "authorization"
                          && value = "Bearer " ^ token)
                         || ((name = "x-api-key"
                              || name = "x-goog-api-key")
                             && value = token))
                       headers
               in
               if authorized then
                 send_all sock
                   "HTTP/1.1 200 OK\r\nContent-Type: \
                    application/json\r\nContent-Length: \
                    11\r\nConnection: close\r\n\r\n{\"ok\":true}"
               else
                 send_json sock 401
                   (error_body
                      "cxu: gateway token required (run sync)")
             end
             else begin
               let body =
                 match header_value headers "transfer-encoding" with
                 | Some value
                   when String.lowercase_ascii value = "chunked"
                   ->
                     read_chunked sock rest
                 | _ -> (
                     match header_value headers "content-length" with
                     | Some value ->
                         let count =
                           Option.value
                             (int_of_string_opt (String.trim value))
                             ~default:0
                         in
                         if count = 0 then ""
                         else if count > 67108864 then
                           raise
                             (Failure
                                "cxu gateway: request body too large")
                         else read_exact sock rest count
                     | None -> "")
               in
               forward_request sock ~meth ~path ~query ~headers
                 ~body
             end
         | _ -> send_json sock 400 (error_body "bad request"))
    | [] -> ()
  with
  | End_of_file -> ()
  | Unix.Unix_error _ -> ()
  | Sys_error _ -> ()
  | Failure message ->
      (* explicit error, never a silent hang or fake success;
         if response bytes already went out this send simply
         fails/closes and the client sees truncation *)
      (try send_json sock 502 (error_body message)
       with Unix.Unix_error _ | Sys_error _ -> ())
  | Upstream_error message ->
      (try
         send_json sock 502
           (error_body ("cxu upstream: " ^ message))
       with Unix.Unix_error _ | Sys_error _ -> ())

let gateway_ensure_cli () =
  match ensure_gateway () with
  | Ok port -> Printf.printf "%d\n%!" port; 0
  | Error message -> prerr_endline message; 1

let gateway_serve () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  (* exported external-client configs embed the port, so a
     client export pins it in the store (gateway.port) and
     later starts reuse it; env still wins. If the pinned
     port is taken, fall back to a random one -- sync
     rewrites opencode entries, external configs then need
     a re-export (status shows the live port). *)
  let requested_port =
    match Sys.getenv_opt "CXU_GATEWAY_PORT" with
    | Some text ->
        Option.value (int_of_string_opt text) ~default:0
    | None -> (
        match
          try
            match get "gateway" (load_store ()) with
            | Some gateway -> get_int "port" gateway
            | None -> None
          with Failure _ -> None
        with
        | Some port when port > 0 && port < 65536 -> port
        | _ -> 0)
  in
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt sock Unix.SO_REUSEADDR true;
  (try
     Unix.bind sock
       (Unix.ADDR_INET
          (Unix.inet_addr_of_string "127.0.0.1", requested_port))
   with Unix.Unix_error _ when requested_port <> 0 ->
     Unix.bind sock
       (Unix.ADDR_INET
          (Unix.inet_addr_of_string "127.0.0.1", 0)));
  Unix.listen sock 64;
  let port =
    match Unix.getsockname sock with
    | Unix.ADDR_INET (_, port) -> port
    | _ -> requested_port
  in
  mkdir_p (config_dir ());
  write_file ~perm:0o600 (gateway_state_path ())
    (Json.to_string_pretty
       (Json.Object
          [
            ("pid", num_int (Unix.getpid ()));
            ("port", num_int port);
            ("exe", Json.String Sys.executable_name);
            ( "exeStamp",
              Json.String
                (gateway_exe_stamp Sys.executable_name) );
            ("startedAt", num_int (now_ms ()));
          ])
    ^ "\n");
  Printf.eprintf "cxu gateway listening on 127.0.0.1:%d\n%!" port;
  while true do
    (* a transient accept/thread failure must not kill the
       whole gateway (every later request then hangs on a
       dead port) *)
    match
      try Ok (Unix.accept sock)
      with Unix.Unix_error _ as error -> Error error
    with
    | Error _ -> Unix.sleepf 0.05
    | Ok (client, _) -> (
        try
          ignore
            (Thread.create
               (fun () ->
                 handle_connection client;
                 try Unix.close client
                 with Unix.Unix_error _ -> ())
               ())
        with _ ->
          (try Unix.close client with Unix.Unix_error _ -> ());
          Unix.sleepf 0.05)
  done

(* ---- external client export (/cxu-relay-<cli>) ----
   Original cxu serves every CLI backend through
   http://127.0.0.1:<port>/api/relay-gateway/<provider>/<group>
   (index.ts gateway route; claude/codebuddy env in
   codeCliFlavors.ts, codex model_providers base_url=<gw>/v1,
   agy AGY_LLM_GATEWAY_URL=<gw>/v1). [on] writes that CLI's
   own config pointing at the gateway + current relay,
   [off] restores the pre-on backup, [status] says exactly
   what is where. Clients whose original backend uses a
   private adapter instead of a public config (auggie
   redirector, kiro AWS-JSON adapter) get env pointing at
   the gateway adapters above. *)

type relay_client = {
  rc_id : string;
  rc_label : string;
  rc_icon : string;
  rc_kind : [ `Codex | `Claude | `Pi | `Cline | `Command_code
            | `Kilo | `Env ];
  rc_note : string;
}

let relay_clients =
  [
    { rc_id = "codex"; rc_label = "Codex"; rc_icon = "⌘";
      rc_kind = `Codex;
      rc_note = "writes ~/.codex/config.toml model_providers (wire_api=responses) + cxu-relay-catalog.json" };
    { rc_id = "claude"; rc_label = "Claude Code"; rc_icon = "✳";
      rc_kind = `Claude;
      rc_note = "writes ~/.claude/settings.json env ANTHROPIC_*" };
    { rc_id = "codebuddy"; rc_label = "CodeBuddy"; rc_icon = "💻";
      rc_kind = `Env;
      rc_note = "env CODEBUDDY_BASE_URL/CODEBUDDY_API_KEY (original flavor env)" };
    { rc_id = "agy"; rc_label = "Antigravity (agy)"; rc_icon = "🚀";
      rc_kind = `Env;
      rc_note = "env AGY_LLM_GATEWAY_URL/API_KEY/WIRE_PROTOCOL/MODELS + launcher (gateway auth, no Google login)" };
    { rc_id = "pi"; rc_label = "pi"; rc_icon = "π";
      rc_kind = `Pi;
      rc_note = "writes ~/.pi/agent/models.json providers.cxu-relay" };
    { rc_id = "meta"; rc_label = "Meta Muse"; rc_icon = "∞";
      rc_kind = `Env;
      rc_note = "env META_API_KEY + muse --provider meta --model --base-url <gw>/v1 launcher/alias; gateway serves /muse-code/models catalog" };
    { rc_id = "grok"; rc_label = "Grok"; rc_icon = "𝕏";
      rc_kind = `Env;
      rc_note = "env GROK_CLI_CHAT_PROXY_BASE_URL/GROK_XAI_API_BASE_URL/XAI_API_KEY" };
    { rc_id = "mini"; rc_label = "Mini"; rc_icon = "◐";
      rc_kind = `Env;
      rc_note = "env MINI_BASE_URL/MINI_API_KEY" };
    { rc_id = "cline"; rc_label = "Cline"; rc_icon = "🧩";
      rc_kind = `Cline;
      rc_note = "writes ~/.cline/settings/providers.json openai-compatible entry" };
    { rc_id = "command-code"; rc_label = "Command Code"; rc_icon = "⌨";
      rc_kind = `Command_code;
      rc_note = "writes ~/.commandcode/providers.json cxu-relay (apiKey is env ref, raw secrets rejected by CLI)" };
    { rc_id = "copilot"; rc_label = "Copilot CLI"; rc_icon = "🐙";
      rc_kind = `Env;
      rc_note = "env COPILOT_PROVIDER_BASE_URL/TYPE/API_KEY/WIRE_API" };
    { rc_id = "kilo"; rc_label = "Kilo"; rc_icon = "⚡";
      rc_kind = `Kilo;
      rc_note = "writes ~/.config/kilo/kilo.json provider.codex-relay" };
    { rc_id = "kiro"; rc_label = "Kiro"; rc_icon = "👻";
      rc_kind = `Env;
      rc_note = "env KIRO_KAS_ENDPOINT/KIRO_KAS_CONTROL_PLANE_ENDPOINT/KIRO_API_KEY to gateway kiro AWS-JSON adapter" };
    { rc_id = "auggie"; rc_label = "Auggie"; rc_icon = "🦉";
      rc_kind = `Env;
      rc_note = "env AUGMENT_API_URL/API_TOKEN/SESSION_AUTH/INDEXING_MODE to gateway auggie redirector" };
    { rc_id = "generic-openai"; rc_label = "Generic OpenAI"; rc_icon = "○";
      rc_kind = `Env; rc_note = "env OPENAI_BASE_URL/OPENAI_API_KEY" };
    { rc_id = "generic-anthropic"; rc_label = "Generic Anthropic"; rc_icon = "✚";
      rc_kind = `Env; rc_note = "env ANTHROPIC_BASE_URL/ANTHROPIC_API_KEY" };
  ]

let relay_client_of_id id =
  List.find_opt (fun client -> client.rc_id = id) relay_clients

let home_dir () =
  match Sys.getenv_opt "HOME" with
  | Some home when home <> "" -> Some home
  | _ -> (
      match Sys.getenv_opt "USERPROFILE" with
      | Some home when home <> "" -> Some home
      | _ -> None)

let relay_client_path client =
  let env name =
    match Sys.getenv_opt name with
    | Some value when String.trim value <> "" -> Some (String.trim value)
    | _ -> None
  in
  let home_join parts =
    match home_dir () with
    | Some home -> Ok (List.fold_left Filename.concat home parts)
    | None -> Error "cxu: no HOME; cannot locate client config"
  in
  match client.rc_id with
  | "codex" -> (
      match env "CODEX_HOME" with
      | Some dir -> Ok (Filename.concat dir "config.toml")
      | None -> home_join [ ".codex"; "config.toml" ])
  | "claude" -> home_join [ ".claude"; "settings.json" ]
  | "pi" -> home_join [ ".pi"; "agent"; "models.json" ]
  | "cline" -> home_join [ ".cline"; "settings"; "providers.json" ]
  | "command-code" -> home_join [ ".commandcode"; "providers.json" ]
  | "kilo" -> (
      let dir =
        match env "XDG_CONFIG_HOME" with
        | Some xdg -> Filename.concat xdg "kilo"
        | None -> (
            match home_dir () with
            | Some home -> Filename.concat (Filename.concat home ".config") "kilo"
            | None -> "kilo")
      in
      let json = Filename.concat dir "kilo.json" in
      let jsonc = Filename.concat dir "kilo.jsonc" in
      if Sys.file_exists json then Ok json
      else if Sys.file_exists jsonc then Ok jsonc
      else Ok json)
  | _ ->
      Ok
        (Filename.concat
           (Filename.concat (config_dir ()) "cxu-export")
           (client.rc_id ^ ".env"))

(* on/off state in its own small file: the info-bar icon
   poll must not parse the whole relay store *)
let relay_clients_state_path () =
  Filename.concat (config_dir ()) "cxu-relay-clients.json"

let relay_clients_state () =
  match read_json_file (relay_clients_state_path ()) with
  | Some json -> json
  | None -> Json.Object []

let relay_client_state client_id =
  get client_id (relay_clients_state ())

let save_relay_client_state client_id entry =
  let state = relay_clients_state () in
  let state =
    match entry with
    | Some entry -> set_field client_id entry state
    | None -> remove_field client_id state
  in
  write_file ~perm:0o600 (relay_clients_state_path ())
    (Json.to_string_pretty state ^ "\n")

(* current relay inference for /cxu-relay-<cli> on and
   setall (user 2026-12-26: every scenario must work or
   guide, never a dead-end error). The TUI's selected model
   usually lives in state/model.json recent[0], NOT in
   opencode.json "model" -- reading only the config made
   on fail with "no active cxu model" while a cxu model
   (anyrouter/codex) was visibly selected. Chain:
   1. opencode.json model = cxu entry
   2. state/model.json recent: first cxu entry
   3. current non-cxu model: same-named cxu provider
      (anyrouter), group holding that model first
   4. any enabled group holding the current model name
   5. enabled groups with key+models, highest priority
      first (note says which was picked and how to change)
   Only truly nothing usable guides to /cxu-replay.
   Returns (provider, group, model, note). *)
let state_model_json_path () =
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  let state_dir =
    match env "XDG_STATE_HOME" with
    | Some dir -> Filename.concat dir "opencode"
    | None -> (
        match env "HOME" with
        | Some home ->
            Filename.concat
              (Filename.concat
                 (Filename.concat home ".local") "state")
              "opencode"
        | None -> ".local/state/opencode")
  in
  Filename.concat state_dir "model.json"

let current_relay store =
  let usable provider group =
    (not (provider_trashed provider))
    && group_enabled group
    && not (group_is_image group)
  in
  let has_key provider group =
    group_keys provider group <> [] || is_free_group provider group
  in
  let by_entry entry model_id =
    List.find_map
      (fun provider ->
        List.find_map
          (fun group ->
            if entry_id provider group = entry && usable provider group
            then Some (provider, group, model_id)
            else None)
          (groups_of provider))
      (providers_of store)
  in
  let config_model =
    match read_json_file (opencode_config_path ()) with
    | Some config -> get_string "model" config
    | None -> None
  in
  let recent =
    match read_json_file (state_model_json_path ()) with
    | Some json -> (
        match get "recent" json with
        | Some (Json.Array items) ->
            List.filter_map
              (fun item ->
                match
                  ( get_string "providerID" item,
                    get_string "modelID" item )
                with
                | Some provider_id, Some model_id
                  when provider_id <> "" && model_id <> "" ->
                    Some (provider_id, model_id)
                | _ -> None)
              items
        | _ -> [])
    | None -> []
  in
  let from_config =
    match config_model with
    | Some model -> (
        match String.index_opt model '/' with
        | Some slash ->
            by_entry
              (String.sub model 0 slash)
              (String.sub model (slash + 1)
                 (String.length model - slash - 1))
        | None -> None)
    | None -> None
  in
  let from_recent_cxu =
    List.find_map
      (fun (provider_id, model_id) -> by_entry provider_id model_id)
      recent
  in
  (* current model as (providerID, modelID): recent[0], else
     config model split *)
  let current =
    match recent with
    | first :: _ -> Some first
    | [] -> (
        match config_model with
        | Some model -> (
            match String.index_opt model '/' with
            | Some slash ->
                Some
                  ( String.sub model 0 slash,
                    String.sub model (slash + 1)
                      (String.length model - slash - 1) )
            | None -> None)
        | None -> None)
  in
  let pick_group provider model_id =
    let groups =
      List.filter (usable provider) (groups_of provider)
    in
    let holding =
      List.filter
        (fun group -> List.mem model_id (sync_models group))
        groups
    in
    match holding with
    | group :: _ -> Some (provider, group, model_id)
    | [] -> (
        match
          List.filter
            (fun group -> sync_models group <> [])
            groups
        with
        | group :: _ ->
            Some (provider, group, List.hd (sync_models group))
        | [] -> (
            match groups with
            | group :: _ -> Some (provider, group, model_id)
            | [] -> None))
  in
  let from_same_provider =
    match current with
    | Some (provider_id, model_id) -> (
        match find_provider store provider_id with
        | Some provider when not (provider_trashed provider) ->
            pick_group provider model_id
        | _ -> None)
    | None -> None
  in
  let from_model_name =
    match current with
    | Some (_, model_id) ->
        List.find_map
          (fun provider ->
            List.find_map
              (fun group ->
                if
                  usable provider group
                  && List.mem model_id (sync_models group)
                then Some (provider, group, model_id)
                else None)
              (groups_of provider))
          (providers_of store)
    | None -> None
  in
  let candidates =
    List.concat_map
      (fun provider ->
        List.filter_map
          (fun group ->
            if usable provider group then Some (provider, group)
            else None)
          (groups_of provider))
      (providers_of store)
  in
  let ranked =
    List.stable_sort
      (fun (_, a) (_, b) ->
        compare
          (Option.value (get_int "priority" b) ~default:0)
          (Option.value (get_int "priority" a) ~default:0))
      candidates
  in
  let first_with predicate =
    List.find_map
      (fun (provider, group) ->
        if predicate provider group then
          Some
            ( provider, group,
              match sync_models group with
              | first :: _ -> first
              | [] -> "" )
        else None)
      ranked
  in
  let inferred_note provider group =
    Some
      (Printf.sprintf
         "inferred relay %s/%s (no cxu model selected); change with: on <provider> <group>"
         (provider_id provider) (group_id group))
  in
  match from_config with
  | Some (provider, group, model) -> Ok (provider, group, model, None)
  | None -> (
      match from_recent_cxu with
      | Some (provider, group, model) ->
          Ok (provider, group, model, None)
      | None -> (
          match from_same_provider with
          | Some (provider, group, model) ->
              Ok
                ( provider, group, model,
                  Some
                    (Printf.sprintf
                       "current model is not a cxu entry; using same-named relay %s/%s"
                       (provider_id provider) (group_id group)) )
          | None -> (
              match from_model_name with
              | Some (provider, group, model) ->
                  Ok
                    ( provider, group, model,
                      Some
                        (Printf.sprintf
                           "current model %s found in relay %s/%s"
                           model (provider_id provider)
                           (group_id group)) )
              | None -> (
                  match
                    first_with (fun provider group ->
                        has_key provider group
                        && sync_models group <> [])
                  with
                  | Some (provider, group, model) ->
                      Ok
                        ( provider, group, model,
                          inferred_note provider group )
                  | None -> (
                      match
                        first_with (fun provider group ->
                            has_key provider group)
                      with
                      | Some (provider, group, model) ->
                          Ok
                            ( provider, group, model,
                              Some
                                (Printf.sprintf
                                   "inferred relay %s/%s (no models fetched yet; fetch in /cxu-replay)"
                                   (provider_id provider)
                                   (group_id group)) )
                      | None -> (
                          match candidates with
                          | (provider, group) :: _ ->
                              Error
                                (Printf.sprintf
                                   "cxu-guide: relay %s/%s has no key yet; add a key in /cxu-replay, then run on again"
                                   (provider_id provider)
                                   (group_id group))
                          | [] ->
                              if providers_of store = [] then
                                Error
                                  "cxu-guide: no relay yet; create one in /cxu-replay (add provider, group, key), then run on again"
                              else
                                Error
                                  "cxu-guide: no enabled relay group; enable a group in /cxu-replay, then run on again"))))))

(* ensure gateway + token, pin the port so exported configs
   survive gateway restarts *)
let relay_gateway_base store provider group =
  match ensure_gateway () with
  | Error message -> Error message
  | Ok port ->
      let store, token = ensure_gateway_token store in
      let gateway =
        match get "gateway" store with
        | Some gateway -> gateway
        | None -> Json.Object []
      in
      let store =
        if get_int "port" gateway = Some port then store
        else
          set_field "gateway"
            (set_field "port" (num_int port) gateway)
            store
      in
      save_store store;
      Ok
        ( Printf.sprintf
            "http://127.0.0.1:%d/api/relay-gateway/%s/%s" port
            (uri_encode_component (provider_id provider))
            (uri_encode_component (group_id group)),
          token, port )

let mask_token token =
  if String.length token <= 8 then "********"
  else String.sub token 0 4 ^ "…" ^ String.sub token (String.length token - 2) 2

let shell_quote text =
  "'" ^ String.concat "'\\''" (String.split_on_char '\'' text) ^ "'"


(* ---- relay launch spec (all 14 CLIs) ----
   Original cxu spawns each CLI itself with gateway env +
   model args (threadTuiLaunch.ts prepareTuiCommand +
   threadTui.ts buildThreadTuiCommand), so no CLI ever
   reaches its own login/eligibility flow: the loopback
   gateway resolves the real upstream credential
   server-side. Our export has no spawn, so [on] writes
   the same env/config plus an executable launcher and a
   shell alias; a new shell's bare CLI is the launcher.
   Key values are the cxu gateway token (original:
   "loopback"/placeholder, its gateway being loopback-
   trust); upstream keys never leave the gateway. *)

let relay_base_models ~model ~models =
  (if model = "" then models else model :: models)
  |> List.map (fun id -> fst (split_context_variant (String.trim id)))
  |> List.filter (fun id -> id <> "")
  |> dedup_strings

let relay_launch_model ~model ~models =
  match relay_base_models ~model ~models with
  | first :: _ -> first
  | [] -> ""

let relay_bin client =
  match client.rc_id with
  | "meta" -> "muse"
  | "kiro" -> "kiro-cli"
  | id -> id

let relay_export_dir () =
  Filename.concat (config_dir ()) "cxu-export"

let relay_wrapper_path client =
  Filename.concat (relay_export_dir ())
    (client.rc_id ^ "-launch"
    ^ if Sys.os_type = "Win32" then ".cmd" else "")

(* claude env (buildClaudeTuiEnv): model slots mapped onto
   real relay models so the /model picker never sends
   Anthropic ids the relay does not serve; bedrock/vertex/
   foundry resets keep a stale shell env from rerouting *)
let claude_env_pairs ~base ~token ~model ~models =
  let slots =
    (if model = "" then models else model :: models)
    |> List.map String.trim
    |> List.filter (fun id -> id <> "")
    |> dedup_strings
  in
  let nth index fallback =
    match List.nth_opt slots index with
    | Some value -> value
    | None -> fallback
  in
  [ ("ANTHROPIC_BASE_URL", base);
    ("ANTHROPIC_API_KEY", token);
    ("CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST", "1") ]
  @ (match slots with
     | [] -> []
     | primary :: _ ->
         [ ("ANTHROPIC_MODEL", primary);
           ("ANTHROPIC_DEFAULT_OPUS_MODEL", nth 0 primary);
           ("ANTHROPIC_DEFAULT_SONNET_MODEL", nth 1 primary);
           ("ANTHROPIC_DEFAULT_HAIKU_MODEL", nth 2 primary);
           ("ANTHROPIC_SMALL_FAST_MODEL", nth 2 primary) ])

(* (unsets, env pairs) the launcher applies, per CLI,
   mirroring prepareTuiCommand's env for that backend *)
let relay_launch_env client ~path ~base ~token ~model ~models
    ~protocol =
  let launch = relay_launch_model ~model ~models in
  match client.rc_id with
  | "codex" ->
      ( [ "OPENAI_BASE_URL" ],
        [ ("CODEX_HOME", Filename.dirname path);
          ("CODEX_UI_RELAY_GATEWAY_TOKEN", token) ] )
  | "claude" ->
      ( [ "ANTHROPIC_AUTH_TOKEN"; "CLAUDE_CODE_OAUTH_TOKEN";
          "ANTHROPIC_CUSTOM_HEADERS"; "ANTHROPIC_UNIX_SOCKET";
          "CLAUDE_CODE_USE_BEDROCK"; "CLAUDE_CODE_USE_VERTEX";
          "CLAUDE_CODE_USE_FOUNDRY"; "CLAUDE_CODE_EFFORT_LEVEL";
          "ANTHROPIC_BEDROCK_BASE_URL"; "ANTHROPIC_VERTEX_BASE_URL";
          "ANTHROPIC_FOUNDRY_BASE_URL" ],
        ("CLAUDE_CONFIG_DIR", Filename.dirname path)
        :: claude_env_pairs ~base ~token ~model ~models )
  | "codebuddy" ->
      (* codebuddy appends /v2 to this base; gateway
         accepts v1 and v2 (codeCliFlavors.ts) *)
      ( [ "CODEBUDDY_AUTH_TOKEN"; "CODEBUDDY_CUSTOM_HEADERS";
          "CODEBUDDY_GATEWAY_AUTH"; "CODEBUDDY_GATEWAY_PASSWORD";
          "ANTHROPIC_API_KEY"; "ANTHROPIC_AUTH_TOKEN";
          "ANTHROPIC_BASE_URL"; "OPENAI_API_KEY"; "OPENAI_BASE_URL" ],
        [ ("CODEBUDDY_BASE_URL", base);
          ("CODEBUDDY_API_KEY", token) ] )
  | "agy" ->
      (* spawn-time conflict clearing, original
         terminalPty: a stale CLOUD_CODE_URL /
         GOOGLE_GEMINI_BASE_URL pulls agy back into the
         Google login path *)
      (* original threadTuiLaunch agy case: gateway URL/key/
         wire + MODELS alias list; buildSafeAgyEnv clears
         CLOUD_CODE_URL/GOOGLE_GEMINI_BASE_URL/GEMINI_API_KEY
         conflicts. Token budgets come from gateway
         /v1/models discovery (positive metadata above). *)
      ( [ "CLOUD_CODE_URL"; "GOOGLE_GEMINI_BASE_URL";
          "GEMINI_API_KEY" ],
        [ ("AGY_LLM_GATEWAY_URL", base ^ "/v1");
          ("AGY_LLM_GATEWAY_API_KEY", token);
          ("AGY_LLM_GATEWAY_WIRE_PROTOCOL", "openai") ]
        @ (match relay_base_models ~model ~models with
           | [] -> []
           | base_models ->
               [ ( "AGY_LLM_GATEWAY_MODELS",
                   String.concat "," base_models ) ]) )
  | "pi" ->
      ( [],
        [ ("PI_HARDWARE_CURSOR", "1");
          ("PI_LAUNCH_BASE_URL", base ^ "/v1");
          ("PI_LAUNCH_API_KEY", token);
          ( "PI_LAUNCH_API",
            if protocol = "openai-response" then
              "openai-responses"
            else "openai-completions" );
          ( "PI_LAUNCH_MODEL",
            String.concat ","
              (relay_base_models ~model ~models) ) ] )
  | "meta" -> ([], [ ("META_API_KEY", token) ])
  | "grok" ->
      ( [],
        [ ("GROK_CLI_CHAT_PROXY_BASE_URL", base ^ "/v1");
          ("GROK_XAI_API_BASE_URL", base ^ "/v1");
          ("XAI_API_KEY", token) ] )
  | "mini" ->
      ( [],
        [ ("MINI_BASE_URL", base ^ "/v1");
          ("MINI_API_KEY", token) ]
        @ (if launch = "" then []
           else [ ("MINI_MODEL", launch) ]) )
  | "cline" ->
      ( [],
        [ ( "CLINE_DATA_DIR",
            Filename.dirname (Filename.dirname path) ) ] )
  | "command-code" ->
      ( [],
        [ ("CXU_COMMAND_CODE_RELAY_KEY", token);
          ("COMMAND_CODE_API_KEY", "cxu-local-byok");
          ("CMD_LOCAL_ONLY", "1") ] )
  | "copilot" ->
      let wire, typ, url =
        ( (if protocol = "openai-response" then "responses"
           else "completions"),
          "openai", base ^ "/v1" )
      in
      ( [],
        [ ("COPILOT_PROVIDER_BASE_URL", url);
          ("COPILOT_PROVIDER_TYPE", typ);
          ("COPILOT_PROVIDER_API_KEY", token);
          ("COPILOT_PROVIDER_WIRE_API", wire) ] )
  | "kilo" -> ([], [ ("KILO_CONFIG", path) ])
  | "kiro" ->
      ( [ "KIRO_KAS_REGION"; "AWS_ENDPOINT_URL_KIRO_RUNTIME";
          "AWS_ENDPOINT_URL_KIRO_CONTROL_PLANE" ],
        [ ("NO_PROXY", "127.0.0.1,localhost");
          ("KIRO_KAS_ENDPOINT", base ^ "/kiro");
          ("KIRO_KAS_CONTROL_PLANE_ENDPOINT", base ^ "/kiro");
          ("KIRO_API_KEY", token) ] )
  | "auggie" ->
      let session_auth =
        Json.to_string
          (Json.Object
             [ ("accessToken", Json.String token);
               ("tenantURL", Json.String (base ^ "/auggie"));
               ( "scopes",
                 Json.Array
                   [ Json.String "email";
                     Json.String "profile";
                     Json.String "offline_access" ] ) ])
      in
      ( [],
        [ ("NO_PROXY", "127.0.0.1,localhost");
          ("AUGMENT_API_URL", base ^ "/auggie");
          ("AUGMENT_API_TOKEN", token);
          ("AUGMENT_SESSION_AUTH", session_auth);
          ("AUGMENT_INDEXING_MODE", "complete") ] )
  | "generic-anthropic" ->
      ( [],
        [ ("ANTHROPIC_BASE_URL", base);
          ("ANTHROPIC_API_KEY", token) ]
        @ (if model = "" then []
           else [ ("ANTHROPIC_MODEL", model) ]) )
  | _ ->
      ( [],
        [ ("OPENAI_BASE_URL", base ^ "/v1");
          ("OPENAI_API_KEY", token) ]
        @ (if model = "" then []
           else [ ("OPENAI_MODEL", model) ]) )

(* default args (buildThreadTuiCommand per backend),
   extra args only when the user passed none, guard flags
   that suppress defaults, and subcommands that must not
   get model flags injected before them *)
let relay_launch_args client ~base ~model ~models ~provider_id
    ~group_id =
  let launch = relay_launch_model ~model ~models in
  let model_args flag =
    if launch = "" then [] else [ flag; launch ]
  in
  match client.rc_id with
  | "codex" ->
      ( model_args "-m"
        @ [ "-c";
            "model_provider='cxu-" ^ provider_id ^ "-"
            ^ group_id ^ "'";
            "-c"; "check_for_update_on_startup=false" ],
        [],
        [ "-m"; "--model" ],
        [ "resume"; "exec"; "login"; "logout"; "mcp";
          "apply"; "cloud"; "features"; "help" ] )
  | "claude" | "codebuddy" ->
      ( model_args "--model", [], [ "--model" ],
        [ "mcp"; "update"; "doctor"; "install"; "help" ] )
  | "agy" ->
      (model_args "--model", [], [ "--model" ],
       [ "login"; "logout"; "help"; "--help"; "-h"; "version" ])
  | "pi" ->
      ( (if launch = "" then []
         else [ "--model"; "cxu-relay/" ^ launch ]),
        [], [ "--model" ],
        [ "install"; "update"; "remove"; "list"; "help" ] )
  | "meta" ->
      ( [ "--provider"; "meta" ] @ model_args "--model"
        @ [ "--base-url"; base ^ "/v1" ],
        [], [ "--model"; "--provider"; "--base-url" ],
        [ "resume"; "exec"; "help" ] )
  | "grok" ->
      (model_args "-m", [], [ "-m"; "--model" ],
       [ "login"; "logout"; "models"; "help"; "--help" ])
  | "mini" -> ([], [], [], [])
  | "cline" ->
      ( [ "--provider"; "openai-compatible" ]
        @ model_args "-m",
        [ "--tui" ], [ "-m"; "--model"; "--provider" ],
        [ "auth"; "help" ] )
  | "command-code" ->
      ( [ "--local-only"; "--skip-onboarding" ]
        @ (if launch = "" then []
           else [ "-m"; "cxu-relay/" ^ launch ]),
        [], [ "-m"; "--model" ], [ "help" ] )
  | "copilot" ->
      ( model_args "--model", [], [ "--model" ],
        [ "sessions"; "login"; "logout"; "version"; "help" ] )
  | "kilo" ->
      ( (if launch = "" then []
         else [ "--model"; "codex-relay/" ^ launch ]),
        [], [ "--model" ],
        [ "run"; "serve"; "auth"; "models"; "help" ] )
  | "kiro" ->
      ( [ "chat" ] @ model_args "--model" @ [ "--v3"; "--tui" ],
        [], [ "--model" ],
        [ "chat"; "login"; "logout"; "whoami"; "help" ] )
  | "auggie" ->
      (model_args "--model", [], [ "--model" ],
       [ "login"; "logout"; "help"; "--help" ])
  | _ -> ([], [], [], [])

let relay_launch_command_text client ~path ~base ~model ~models
    ~provider_id ~group_id =
  let args, _, _, _ =
    relay_launch_args client ~base ~model ~models ~provider_id
      ~group_id
  in
  let explicit =
    relay_bin client
    ^ String.concat ""
        (List.map (fun arg -> " " ^ shell_quote arg) args)
  in
  match client.rc_kind with
  | `Env ->
      "source " ^ shell_quote path ^ " && " ^ explicit
  | _ -> explicit

let relay_env_lines client ~path ~base ~token ~model ~models
    ~protocol ~provider_id ~group_id =
  let export name value =
    "export " ^ name ^ "=" ^ shell_quote value
  in
  let unsets, pairs =
    relay_launch_env client ~path ~base ~token ~model ~models
      ~protocol
  in
  let header =
    match client.rc_id with
    | "agy" ->
        [ "# agy gateway mode: no Google login needed; bare agy";
          "# without this env still goes to Google eligibility." ]
    | "meta" ->
        [ "# muse relay mode: no Meta login needed; the gateway";
          "# serves /muse-code/models and /v1/responses." ]
    | _ -> []
  in
  header
  @ [ "# run: "
      ^ relay_launch_command_text client ~path ~base ~model
          ~models ~provider_id ~group_id;
      "# or:  " ^ shell_quote (relay_wrapper_path client)
      ^ "   (sets env, clears conflicts, adds model args)" ]
  @ (match unsets with
     | [] -> []
     | _ -> [ "unset " ^ String.concat " " unsets ])
  @ List.map (fun (name, value) -> export name value) pairs
  @ (if
       client.rc_id = "agy"
       && relay_base_models ~model ~models = []
     then
       [ "# WARNING: no models fetched for this group yet;";
         "# fetch models in /cxu-replay, then run on again" ]
     else [])

(* inbound wire each CLI speaks to the gateway; pi/kilo
   follow the group protocol in config, copilot picks its
   wire by group protocol *)
let relay_client_wire client protocol =
  match client.rc_id with
  | "codex" | "meta" -> "openai-response"
  | "claude" | "codebuddy" | "generic-anthropic" -> "anthropic"
  | "copilot" -> (
      match protocol with
      | "anthropic" -> "anthropic"
      | "openai-response" -> "openai-response"
      | _ -> "openai")
  | "pi" | "kilo" -> protocol
  | _ -> "openai"

let protocol_warning client protocol =
  let wire = relay_client_wire client protocol in
  if wire = protocol || (wire = "openai" && protocol = "mistral")
  then None
  else if xp_supported wire protocol then
    Some
      (Printf.sprintf
         "note: %s speaks %s, group protocol is %s; gateway translates cross-protocol (buffered, no incremental streaming on translated turns)"
         client.rc_label wire protocol)
  else
    Some
      (Printf.sprintf
         "WARNING: %s speaks %s but group protocol is %s; gateway cannot translate that pair and will refuse (400). Pick a matching group or change the group Response protocol."
         client.rc_label wire protocol)


(* merge into the client's own config, preserving unrelated
   fields; returns full new file content + preview snippet *)
(* Per-model context/output for client catalog exports:
   group contextWindow / modelCapabilities win (same
   precedence as the gateway /v1/models catalog), unknown
   models keep the client's reference defaults, always
   positive. *)
let relay_model_limits group id ~default_context
    ~default_output =
  let caps =
    match get "modelCapabilities" group with
    | Some caps -> get id caps
    | None -> None
  in
  let cap field =
    Option.bind caps (fun caps ->
        match get_int field caps with
        | Some value when value > 0 -> Some value
        | _ -> None)
  in
  let context =
    match get_int "contextWindow" group with
    | Some value when value >= 1024 -> value
    | _ ->
        Option.value (cap "contextWindow")
          ~default:default_context
  in
  let output =
    Option.value (cap "maxOutputTokens")
      ~default:default_output
  in
  (context, output)

(* Codex model catalog (model_catalog_json): codex only
   knows its bundled slugs, so relay models fell back to
   synthetic metadata (visibility none, fixed 272k context)
   and never showed in its picker. Write the full catalog
   beside config.toml in codex ModelsResponse shape:
   required ModelInfo fields mirror codex
   model_info_from_slug fallback, except visibility list
   and context_window from group caps (relay_model_limits,
   same precedence as pi/kilo). No reasoning levels are
   claimed: unknown upstreams may reject reasoning effort,
   and codex treats an empty list as no picker. *)
let codex_catalog_path path =
  Filename.concat (Filename.dirname path)
    "cxu-relay-catalog.json"

let codex_catalog_models ~model ~models =
  (if model = "" then models else model :: models)
  |> dedup_strings

let codex_catalog_content group ~model ~models =
  match codex_catalog_models ~model ~models with
  | [] -> None
  | ids ->
      let entry index id =
        let context, _output =
          relay_model_limits group id ~default_context:128000
            ~default_output:8192
        in
        Json.Object
          [ ("slug", Json.String id);
            ("display_name", Json.String id);
            ("description", Json.String "cxu relay model");
            ("supported_reasoning_levels", Json.Array []);
            ("shell_type", Json.String "shell_command");
            ("visibility", Json.String "list");
            ("supported_in_api", Json.Bool true);
            ("priority", num_int (index + 1));
            ("availability_nux", Json.Null);
            ("upgrade", Json.Null);
            (* codex rejects catalog models without an
               instruction source (base_instructions or
               model_messages.instructions_template); unknown
               slugs get codex fallback instructions, catalog
               models must carry their own *)
            ( "model_messages",
              Json.Object
                [ ( "instructions_template",
                    Json.String
                      "You are a coding agent running in the Codex CLI, a terminal-based coding assistant. You and the user share a workspace, and your job is to collaborate with them until their intended goal is completely handled.\n\nBe precise, safe, and helpful. Communicate efficiently, keep the user informed about ongoing actions without unnecessary detail, and prioritize actionable guidance.\n\n# How you work\n\n- Read AGENTS.md files in the workspace and follow them; deeper files win, and the user's direct instructions outrank them all.\n- Explore before editing: read the relevant code and tests, then make the smallest change that fully handles the task.\n- Use the shell tool to inspect, build, and test. Prefer fast search tools such as rg when available.\n- Respect the sandbox and approval settings you are given; when a command needs approval, request it instead of working around it.\n- Never revert or overwrite changes you did not make unless the user asks.\n- Verify your work: run the relevant tests or checks, and report what you actually ran and what it showed.\n- Do not claim success you have not verified; state remaining gaps plainly.\n\n# Final answer\n\nBe concise and direct. Summarize what changed, where, and how it was verified. Mention anything left undone or blocked." ) ] );
            ("support_verbosity", Json.Bool false);
            ("default_verbosity", Json.Null);
            ("apply_patch_tool_type", Json.Null);
            ("web_search_tool_type", Json.String "text");
            ( "truncation_policy",
              Json.Object
                [ ("mode", Json.String "bytes");
                  ("limit", num_int 10000) ] );
            ("context_window", num_int context);
            ("max_context_window", num_int context);
            ("effective_context_window_percent", num_int 95);
            ("experimental_supported_tools", Json.Array []);
            ( "input_modalities",
              Json.Array [ Json.String "text" ] );
            ( "supports_reasoning_summary_parameter",
              Json.Bool false ) ]
      in
      Some
        (Json.to_string_pretty
           (Json.Object
              [ ( "models",
                  Json.Array (List.mapi entry ids) ) ])
        ^ "\n")

let relay_client_content client ~path ~base ~token ~model ~models
    ~protocol ~provider_id ~group_id ~group =
  let existing =
    if Sys.file_exists path then Some (read_file path) else None
  in
  let parse_existing () =
    match existing with
    | None -> Ok (Json.Object [])
    | Some text -> (
        match Json.parse text with
        | Ok (Json.Object _ as json) -> Ok json
        | Ok _ -> Error (path ^ " is not a JSON object; refusing to overwrite")
        | Error _ ->
            Error
              (path
             ^ " is not valid JSON; refusing to overwrite (fix or move it first)"))
  in
  match client.rc_kind with
  | `Env ->
      let lines =
        [ "# cxu relay export for " ^ client.rc_label
          ^ " (" ^ provider_id ^ "/" ^ group_id ^ ")";
          "# source this file, then run " ^ client.rc_id ]
        @ relay_env_lines client ~path ~base ~token ~model ~models
            ~protocol ~provider_id ~group_id
      in
      (* preview snippet must not carry the gateway token *)
      let snippet =
        if token = "" then lines
        else
          List.map
            (fun line -> replace_all line token (mask_token token))
            lines
      in
      Ok (String.concat "\n" lines ^ "\n", snippet)
  | `Claude -> (
      match parse_existing () with
      | Error _ as error -> error
      | Ok config ->
          (* buildClaudeTuiEnv + buildClaudeTuiSettingsJson:
             model slots on relay models, provider-managed
             flag, bedrock/vertex/foundry resets, picker
             replaced with relay models *)
          let pairs =
            claude_env_pairs ~base ~token ~model ~models
          in
          let env =
            match get "env" config with
            | Some (Json.Object _ as env) -> env
            | _ -> Json.Object []
          in
          let env =
            List.fold_left
              (fun env (name, value) ->
                set_field name (Json.String value) env)
              env pairs
          in
          let env =
            env
            |> set_field "ANTHROPIC_AUTH_TOKEN" (Json.String "")
            |> set_field "CLAUDE_CODE_USE_BEDROCK" (Json.String "")
            |> set_field "CLAUDE_CODE_USE_VERTEX" (Json.String "")
            |> set_field "CLAUDE_CODE_USE_FOUNDRY" (Json.String "")
            |> set_field "CLAUDE_CODE_EFFORT_LEVEL" (Json.String "")
          in
          let config =
            config |> set_field "env" env
            |> set_field "skipDangerousModePermissionPrompt"
                 (Json.Bool true)
          in
          let config =
            if model = "" then config
            else set_field "model" (Json.String model) config
          in
          let picker_models =
            (if model = "" then models else model :: models)
            |> dedup_strings
          in
          let config =
            match picker_models with
            | [] -> config
            | _ ->
                set_field "modelPicker"
                  (Json.Object
                     [ ( "options",
                         Json.Array
                           (List.map
                              (fun id ->
                                Json.Object
                                  [ ("model", Json.String id);
                                    ("label", Json.String id) ])
                              picker_models) );
                       ( "replaceBuiltInOptions",
                         Json.Bool true ) ])
                  config
          in
          Ok
            ( Json.to_string_pretty config ^ "\n",
              [ "\"env\": {";
                "  \"ANTHROPIC_BASE_URL\": \"" ^ base ^ "\",";
                "  \"ANTHROPIC_API_KEY\": \"" ^ mask_token token ^ "\",";
                "  \"CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST\": \"1\""
                ^ (if model = "" then "" else ",");
              ]
              @ (if model = "" then []
                 else
                   [ "  \"ANTHROPIC_MODEL\": \"" ^ model ^ "\",";
                     "  \"ANTHROPIC_DEFAULT_OPUS/SONNET/HAIKU_MODEL\": relay models" ])
              @ [ "}";
                  "\"modelPicker\": relay models (replaceBuiltInOptions)" ] ))
  | `Pi -> (
      match parse_existing () with
      | Error _ as error -> error
      | Ok config ->
          let providers =
            match get "providers" config with
            | Some (Json.Object _ as providers) -> providers
            | _ -> Json.Object []
          in
          let api, url =
            match protocol with
            | "anthropic" -> ("anthropic-messages", base)
            | "openai-response" -> ("openai-responses", base ^ "/v1")
            | "gemini" -> ("google-generative-ai", base)
            | _ -> ("openai-completions", base ^ "/v1")
          in
          let entry =
            Json.Object
              [ ("name", Json.String "cxu relay");
                ("baseUrl", Json.String url);
                ("apiKey", Json.String token);
                ("api", Json.String api);
                ( "models",
                  Json.Array
                    (List.map
                       (fun id ->
                         let context, output =
                           relay_model_limits group id
                             ~default_context:128000
                             ~default_output:32768
                         in
                         Json.Object
                           [ ("id", Json.String id);
                             ("name", Json.String (id ^ " (Relay)"));
                             ("reasoning", Json.Bool true);
                             ( "input",
                               Json.Array
                                 [ Json.String "text";
                                   Json.String "image" ] );
                             ( "cost",
                               Json.Object
                                 [ ("input", num_int 0);
                                   ("output", num_int 0);
                                   ("cacheRead", num_int 0);
                                   ("cacheWrite", num_int 0) ] );
                             ("contextWindow", num_int context);
                             ("maxTokens", num_int output);
                             ( "compat",
                               Json.Object
                                 [ ("supportsStore", Json.Bool false);
                                   ( "supportsDeveloperRole",
                                     Json.Bool true );
                                   ( "supportsReasoningEffort",
                                     Json.Bool true );
                                   ( "supportsUsageInStreaming",
                                     Json.Bool true );
                                   ( "supportsStrictMode",
                                     Json.Bool false );
                                   ( "maxTokensField",
                                     Json.String "max_tokens" ) ] ) ])
                       models) ) ]
          in
          let config =
            set_field "providers"
              (set_field "cxu-relay" entry providers)
              config
          in
          Ok
            ( Json.to_string_pretty config ^ "\n",
              [ "\"providers\": { \"cxu-relay\": {";
                "  \"baseUrl\": \"" ^ url ^ "\", \"api\": \"" ^ api ^ "\",";
                "  \"apiKey\": \"" ^ mask_token token ^ "\",";
                "  \"models\": [" ^ String.concat ", " models ^ "] } }" ] ))
  | `Cline -> (
      match parse_existing () with
      | Error _ as error -> error
      | Ok config ->
          let providers =
            match get "providers" config with
            | Some (Json.Object _ as providers) -> providers
            | _ -> Json.Object []
          in
          let entry =
            Json.Object
              [ ( "settings",
                  Json.Object
                    [ ("provider", Json.String "openai-compatible");
                      ("apiKey", Json.String token);
                      ("baseUrl", Json.String (base ^ "/v1"));
                      ( "model",
                        Json.String
                          (fst (split_context_variant model)) ) ] );
                ( "updatedAt",
                  Json.String
                    (let t = Unix.gmtime (Unix.time ()) in
                     Printf.sprintf
                       "%04d-%02d-%02dT%02d:%02d:%02d.000Z"
                       (t.Unix.tm_year + 1900) (t.Unix.tm_mon + 1)
                       t.Unix.tm_mday t.Unix.tm_hour t.Unix.tm_min
                       t.Unix.tm_sec) );
                ("tokenSource", Json.String "manual") ]
          in
          let config =
            config
            |> set_field "providers"
                 (set_field "openai-compatible" entry providers)
            |> set_field "lastUsedProvider"
                 (Json.String "openai-compatible")
          in
          let config =
            config
            |> (fun c ->
                 if get "version" c = None then
                   set_field "version" (num_int 1) c
                 else c)
            |> (fun c ->
                 if get "modes" c = None then
                   set_field "modes" (Json.Object []) c
                 else c)
          in
          Ok
            ( Json.to_string_pretty config ^ "\n",
              [ "\"providers\": { \"openai-compatible\": { \"settings\": {";
                "  \"baseUrl\": \"" ^ base ^ "/v1\", \"model\": \"" ^ model ^ "\",";
                "  \"apiKey\": \"" ^ mask_token token ^ "\" } } }";
                "\"lastUsedProvider\": \"openai-compatible\"" ] ))
  | `Command_code -> (
      match parse_existing () with
      | Error _ as error -> error
      | Ok config ->
          let providers =
            match get "provider" config with
            | Some (Json.Object _ as providers) -> providers
            | _ -> Json.Object []
          in
          let entry =
            Json.Object
              [ ("api", Json.String "openai-completions");
                ("baseURL", Json.String (base ^ "/v1"));
                ( "apiKey",
                  Json.String "{env:CXU_COMMAND_CODE_RELAY_KEY}" );
                ( "models",
                  Json.Object
                    (List.map
                       (fun id -> (id, Json.Object []))
                       models) ) ]
          in
          let config =
            set_field "provider"
              (set_field "cxu-relay" entry providers)
              config
          in
          Ok
            ( Json.to_string_pretty config ^ "\n",
              [ "\"provider\": { \"cxu-relay\": {";
                "  \"api\": \"openai-completions\",";
                "  \"baseURL\": \"" ^ base ^ "/v1\",";
                "  \"apiKey\": \"{env:CXU_COMMAND_CODE_RELAY_KEY}\",";
                "  \"models\": [" ^ String.concat ", " models ^ "] } }";
                "# also required (raw secrets rejected by CLI):";
                "export CXU_COMMAND_CODE_RELAY_KEY=" ^ shell_quote token;
                "export COMMAND_CODE_API_KEY='cxu-local-byok'" ] ))
  | `Kilo -> (
      match parse_existing () with
      | Error _ as error -> error
      | Ok config ->
          let providers =
            match get "provider" config with
            | Some (Json.Object _ as providers) -> providers
            | _ -> Json.Object []
          in
          let npm = npm_of_protocol protocol in
          let url =
            if protocol = "openai" || protocol = "mistral"
               || protocol = "openai-response"
            then base ^ "/v1"
            else base
          in
          let entry =
            Json.Object
              [ ("npm", Json.String npm);
                ("name", Json.String "cxu relay");
                ( "options",
                  Json.Object
                    [ ("baseURL", Json.String url);
                      ("apiKey", Json.String token) ] );
                ( "models",
                  Json.Object
                    (List.map
                       (fun id ->
                         let context, output =
                           relay_model_limits group id
                             ~default_context:128000
                             ~default_output:8192
                         in
                         ( id,
                           Json.Object
                             [ ("name", Json.String id);
                               ( "limit",
                                 Json.Object
                                   [ ("context", num_int context);
                                     ("output", num_int output) ] ) ] ))
                       models) ) ]
          in
          let config =
            config
            |> set_field "provider"
                 (set_field "codex-relay" entry providers)
          in
          let launch_model = fst (split_context_variant model) in
          let config =
            config
            |> set_field "enabled_providers"
                 (Json.Array [ Json.String "codex-relay" ])
          in
          let config =
            if launch_model = "" then config
            else
              config
              |> set_field "model"
                   (Json.String ("codex-relay/" ^ launch_model))
              |> set_field "small_model"
                   (Json.String ("codex-relay/" ^ launch_model))
          in
          Ok
            ( Json.to_string_pretty config ^ "\n",
              [ "\"provider\": { \"codex-relay\": { \"npm\": \"" ^ npm ^ "\",";
                "  \"options\": { \"baseURL\": \"" ^ url ^ "\",";
                "    \"apiKey\": \"" ^ mask_token token ^ "\" },";
                "  \"models\": [" ^ String.concat ", " models ^ "] } }"
              ]
              @ (if model = "" then []
                 else
                   [ "\"model\": \"codex-relay/"
                     ^ fst (split_context_variant model) ^ "\"" ]) ))
  | `Codex ->
      let provider_key = "cxu-" ^ provider_id ^ "-" ^ group_id in
      let section =
        [ "[model_providers." ^ provider_key ^ "]";
          "name = \"cxu relay " ^ provider_id ^ "/" ^ group_id ^ "\"";
          "base_url = \"" ^ base ^ "/v1\"";
          "wire_api = \"responses\"";
          "env_key = \"CODEX_UI_RELAY_GATEWAY_TOKEN\"";
          "supports_websockets = false";
          "stream_max_retries = 5";
          "experimental_bearer_token = \"" ^ token ^ "\"";
          "requires_openai_auth = false" ]
      in
      let preview =
        List.map
          (fun line ->
            if contains_sub line "experimental_bearer_token" then
              "experimental_bearer_token = \"" ^ mask_token token ^ "\""
            else line)
          section
        @ (if model = "" then []
           else
             [ "# top-level:";
               "model_provider = \"" ^ provider_key ^ "\"";
               "model = \"" ^ model ^ "\"" ])
        @ (match codex_catalog_content group ~model ~models with
           | None -> []
           | Some _ ->
               [ "model_catalog_json = \""
                 ^ codex_catalog_path path ^ "\"";
                 "model_context_window = <group caps>" ])
      in
      let lines =
        match existing with
        | None -> []
        | Some text -> String.split_on_char '\n' text
      in
      (* drop our previous section, keep everything else *)
      let rec strip in_ours = function
        | [] -> []
        | line :: rest ->
            let trimmed = String.trim line in
            let is_header =
              String.length trimmed > 0 && trimmed.[0] = '['
            in
            if is_header then
              let ours =
                trimmed = "[model_providers." ^ provider_key ^ "]"
                || (String.length trimmed > 18
                    && String.sub trimmed 0 18 = "[model_providers."
                    && contains_sub trimmed "cxu-")
              in
              if ours then strip true rest
              else line :: strip false rest
            else if in_ours then strip true rest
            else line :: strip false rest
      in
      let lines = strip false lines in
      (* top-level model/model_provider before first section *)
      let set_top_raw key rendered lines =
        let rec go seen_section = function
          | [] -> ([], false)
          | line :: rest ->
              let trimmed = String.trim line in
              if
                (not seen_section)
                && String.length trimmed > String.length key
                && String.sub trimmed 0 (String.length key) = key
                && (let rest_trim =
                      String.trim
                        (String.sub trimmed (String.length key)
                           (String.length trimmed - String.length key))
                    in
                    String.length rest_trim > 0
                    && rest_trim.[0] = '=')
              then ((key ^ " = " ^ rendered) :: rest, true)
              else
                let rest, done_ =
                  go
                    (seen_section
                    || (String.length trimmed > 0
                        && trimmed.[0] = '['))
                    rest
                in
                (line :: rest, done_)
        in
        match go false lines with
        | lines, true -> lines
        | lines, false -> (key ^ " = " ^ rendered) :: lines
      in
      let toml_string value =
        "\""
        ^ replace_all
            (replace_all value "\\" "\\\\")
            "\"" "\\\""
        ^ "\""
      in
      let set_top key value lines =
        set_top_raw key (toml_string value) lines
      in
      let lines =
        if model = "" then lines
        else
          lines
          |> set_top "model" model
          |> set_top "model_provider" provider_key
      in
      let lines =
        match codex_catalog_content group ~model ~models with
        | None -> lines
        | Some _ ->
            let context, _output =
              relay_model_limits group
                (if model = "" then
                   match models with
                   | first :: _ -> first
                   | [] -> ""
                 else model)
                ~default_context:128000 ~default_output:8192
            in
            lines
            |> set_top "model_catalog_json"
                 (codex_catalog_path path)
            |> set_top_raw "model_context_window"
                 (string_of_int context)
      in
      let body =
        String.concat "\n" lines |> String.trim
      in
      let content =
        (if body = "" then "" else body ^ "\n\n")
        ^ String.concat "\n" section ^ "\n"
      in
      Ok (content, preview)

(* ---- launch wrapper + shell profile alias (all CLIs) ----
   on alone only wrote config/env, so a bare CLI in a
   fresh shell still took its own login path (user
   screenshots: agy eligibility, muse Log in). Original
   cxu spawns the CLI with gateway env + model args; our
   export instead writes an executable launcher and a
   marked alias block in the user's shell profile, so a
   new shell's bare CLI is the launcher. off removes
   exactly the marked block (backup kept beside the
   profile) and the launcher; user edits outside the
   block survive. *)

let relay_profile_marker_begin client =
  "# >>> cxu-relay-" ^ client.rc_id
  ^ " (generated; /cxu-relay-" ^ client.rc_id
  ^ " off removes) >>>"

let relay_profile_marker_end client =
  "# <<< cxu-relay-" ^ client.rc_id ^ " <<<"

(* drop this client's marked block (begin..end inclusive);
   text without a complete block is returned unchanged *)
let strip_relay_profile_block client text =
  let lines = String.split_on_char '\n' text in
  let rec go kept = function
    | [] -> List.rev kept
    | line :: rest
      when String.trim line = relay_profile_marker_begin client ->
        (* missing end marker: keep everything after begin
           (user content must not be deleted to EOF) *)
        let rec skip acc = function
          | [] -> None
          | line :: rest
            when String.trim line
                 = relay_profile_marker_end client -> Some rest
          | line :: rest -> skip (line :: acc) rest
        in
        (match skip [] rest with
         | Some after -> go kept after
         | None -> go (line :: kept) rest)
    | line :: rest -> go (line :: kept) rest
  in
  String.concat "\n" (go [] lines)

(* follow profile symlinks (dotfiles) so the atomic rename
   in write_file never replaces the link itself *)
let resolve_symlink path =
  let rec go depth path =
    if depth <= 0 then path
    else
      match (try Some (Unix.lstat path) with Unix.Unix_error _ -> None) with
      | Some { Unix.st_kind = Unix.S_LNK; _ } -> (
          match
            (try Some (Unix.readlink path) with Unix.Unix_error _ -> None)
          with
          | Some target ->
              go (depth - 1)
                (if Filename.is_relative target then
                   Filename.concat (Filename.dirname path) target
                 else target)
          | None -> path)
      | _ -> path
  in
  go 10 path

let relay_profile_path () =
  if Sys.os_type = "Win32" then None
  else
    match home_dir () with
    | None -> None
    | Some home -> (
        let shell =
          match Sys.getenv_opt "SHELL" with
          | Some shell -> Filename.basename (String.trim shell)
          | None -> ""
        in
        match shell with
        | "zsh" -> Some (Filename.concat home ".zshrc")
        | "bash" -> Some (Filename.concat home ".bashrc")
        | "sh" | "dash" | "ksh" ->
            Some (Filename.concat home ".profile")
        | _ -> None)

let relay_wrapper_content client ~path ~base ~token ~model
    ~models ~protocol ~provider_id ~group_id =
  let bin = relay_bin client in
  let args, noargs, guards, skips =
    relay_launch_args client ~base ~model ~models ~provider_id
      ~group_id
  in
  let unsets, pairs =
    relay_launch_env client ~path ~base ~token ~model ~models
      ~protocol
  in
  if Sys.os_type = "Win32" then
    String.concat "\r\n"
      ([ "@echo off";
         "rem cxu-relay-" ^ client.rc_id
         ^ " launcher (generated; /cxu-relay-" ^ client.rc_id
         ^ " off removes)" ]
      @ List.map (fun name -> "set \"" ^ name ^ "=\"") unsets
      @ List.map
          (fun (name, value) ->
            "set \"" ^ name ^ "=" ^ value ^ "\"")
          pairs
      @ [ "where " ^ bin
          ^ " >nul 2>nul || (echo cxu: " ^ bin
          ^ " not found in PATH 1>&2 & exit /b 127)";
          bin ^ " "
          ^ String.concat " " args
          ^ (if args = [] then "%*" else " %*") ])
    ^ "\r\n"
  else
    let quoted_args =
      String.concat " " (List.map shell_quote args)
    in
    let quoted_noargs =
      String.concat " "
        (List.map shell_quote (args @ noargs))
    in
    let guard_case =
      match guards with
      | [] -> []
      | _ ->
          [ "case \" $* \" in";
            "  "
            ^ String.concat "|"
                (List.concat_map
                   (fun flag ->
                     [ "*\" " ^ flag ^ " \"*";
                       "*\" " ^ flag ^ "=\"*" ])
                   guards)
            ^ ") exec \"$real_bin\" \"$@\" ;;";
            "esac" ]
    in
    let skip_case =
      match skips with
      | [] -> []
      | _ ->
          [ "case \"${1:-}\" in";
            "  " ^ String.concat "|" skips
            ^ ") exec \"$real_bin\" \"$@\" ;;";
            "esac" ]
    in
    String.concat "\n"
      ([ "#!/bin/sh";
         "# cxu-relay-" ^ client.rc_id
         ^ " launcher (generated; /cxu-relay-" ^ client.rc_id
         ^ " off removes)";
         "# gateway env + model args, original cxu spawn";
         "# semantics: no CLI login / eligibility flow." ]
      @ (match unsets with
         | [] -> []
         | _ -> [ "unset " ^ String.concat " " unsets ])
      @ List.map
          (fun (name, value) ->
            "export " ^ name ^ "=" ^ shell_quote value)
          pairs
      @ [ "# restart a stale/dead gateway after plugin upgrade";
          shell_quote (gateway_sibling ())
          ^ " gateway-ensure >/dev/null 2>&1 || true";
          "real_bin=$(command -v " ^ bin ^ " 2>/dev/null || true)";
          "if [ -z \"$real_bin\" ]; then";
          "  echo \"cxu: " ^ bin
          ^ " not found in PATH; install it first\" >&2";
          "  exit 127";
          "fi" ]
      @ guard_case @ skip_case
      @ [ "if [ $# -eq 0 ]; then";
          "  exec \"$real_bin\""
          ^ (if quoted_noargs = "" then ""
             else " " ^ quoted_noargs);
          "fi";
          "exec \"$real_bin\""
          ^ (if quoted_args = "" then ""
             else " " ^ quoted_args)
          ^ " \"$@\"" ])
    ^ "\n"

(* every env var this client's launcher sets or clears;
   off prints these so an already-open shell can be
   restored exactly (original cxu spawns per process, so
   off there is just process exit; our profile function
   must not strand a stale alias/env in a live shell) *)
let relay_client_env_names client =
  let unsets, pairs =
    relay_launch_env client ~path:"" ~base:"" ~token:""
      ~model:"m" ~models:[ "m" ] ~protocol:"openai"
  in
  dedup_strings (unsets @ List.map fst pairs)

(* write launcher + profile alias; returns (lines, state
   fields). Never fails the whole on: a profile problem
   degrades to the explicit launch command. *)
let relay_install_launch client ~path ~base ~token ~model
    ~models ~protocol ~provider_id ~group_id ~previous =
  let wrapper = relay_wrapper_path client in
  let bin = relay_bin client in
  let lines = ref [] in
  let fields = ref [ ("wrapper", Json.String wrapper) ] in
  (try
     write_file ~perm:0o700 wrapper
       (relay_wrapper_content client ~path ~base ~token ~model
          ~models ~protocol ~provider_id ~group_id);
     (try Unix.chmod wrapper 0o700 with Unix.Unix_error _ -> ());
     lines :=
       [ "launch: " ^ wrapper ^ "  (or: "
         ^ relay_launch_command_text client ~path ~base ~model
             ~models ~provider_id ~group_id
         ^ ")" ]
   with exn ->
     lines :=
       [ "WARNING: could not write launcher " ^ wrapper ^ ": "
         ^ Printexc.to_string exn;
         "launch: "
         ^ relay_launch_command_text client ~path ~base ~model
             ~models ~provider_id ~group_id ]);
  (match relay_profile_path () with
   | None ->
       lines :=
         !lines
         @ [ "new shells: no POSIX profile detected (SHELL unset/fish/Windows); use the launch command above, or alias "
             ^ bin ^ "=" ^ shell_quote wrapper ]
   | Some profile -> (
       try
         let target = resolve_symlink profile in
         let existed = Sys.file_exists target in
         let current = if existed then read_file target else "" in
         let had_block =
           contains_sub current
             (relay_profile_marker_begin client)
         in
         let had_any_block =
           contains_sub current "# >>> cxu-relay-"
         in
         let stripped =
           strip_relay_profile_block client current
         in
         let had_original =
           if had_block then
             match previous with
             | Some state ->
                 get_bool "profileHadOriginal" state = Some true
             | None -> true
           else existed && not had_any_block
         in
         (* backup the pre-on profile exactly once per cycle:
            a re-on (or another client's block) must not back
            up our own alias as the "original" *)
         if existed && not had_any_block then
           write_file ~perm:0o600 (target ^ ".cxu-bak") current;
         let separator =
           if stripped = "" then ""
           else if stripped.[String.length stripped - 1] = '\n'
           then ""
           else "\n"
         in
         (* shell function, not a bare alias: after off
            deletes the launcher, an already-open shell
            still holding this definition falls through to
            the real CLI with gateway env cleared instead
            of "agy-launch: No such file" (user 207).
            Re-on rewrites the block (refresh). *)
         let env_names = relay_client_env_names client in
         let block =
           relay_profile_marker_begin client ^ "\n"
           ^ bin ^ "() { if [ -x " ^ shell_quote wrapper
           ^ " ]; then " ^ shell_quote wrapper
           ^ " \"$@\"; else unset "
           ^ String.concat " " env_names
           ^ "; command " ^ bin ^ " \"$@\"; fi; }\n"
           ^ relay_profile_marker_end client ^ "\n"
         in
         write_file ~perm:0o644 target (stripped ^ separator ^ block);
         fields :=
           !fields
           @ [ ("profile", Json.String target);
               ("profileHadOriginal", Json.Bool had_original) ];
         lines :=
           !lines
           @ [ "new shells: " ^ bin ^ " launcher function installed in "
               ^ target
               ^ (if existed && not had_any_block then
                    " (backup: " ^ target ^ ".cxu-bak)"
                  else "")
               ^ "; already-open shells: run the launch command or source "
               ^ target ]
       with exn ->
         lines :=
           !lines
           @ [ "WARNING: could not update shell profile: "
               ^ Printexc.to_string exn ^ "; alias " ^ bin ^ "="
               ^ shell_quote wrapper ^ " manually" ]));
  (!lines, !fields)

(* off-side cleanup: launcher + marked profile block.
   Runs even when state is already gone (crash leftovers),
   deriving paths the same way on did. *)
let relay_remove_launch client ~state =
  let lines = ref [] in
  let wrapper =
    match state with
    | Some state -> (
        match get_string "wrapper" state with
        | Some wrapper -> wrapper
        | None -> relay_wrapper_path client)
    | None -> relay_wrapper_path client
  in
  (if Sys.file_exists wrapper then
     try
       let content = read_file wrapper in
       if
         contains_sub content
           ("cxu-relay-" ^ client.rc_id ^ " launcher")
       then begin
         Sys.remove wrapper;
         lines := !lines @ [ "removed launcher " ^ wrapper ]
       end
       else
         lines :=
           !lines
           @ [ "kept " ^ wrapper
               ^ " (not the generated launcher; edited?)" ]
     with exn ->
       lines :=
         !lines
         @ [ "WARNING: could not remove launcher " ^ wrapper
             ^ ": " ^ Printexc.to_string exn ]);
  let profile =
    match state with
    | Some state -> (
        match get_string "profile" state with
        | Some profile -> Some profile
        | None -> relay_profile_path ())
    | None -> relay_profile_path ()
  in
  (match profile with
   | None -> ()
   | Some profile -> (
       try
         let target = resolve_symlink profile in
         if Sys.file_exists target then begin
           let current = read_file target in
           if
             contains_sub current
               (relay_profile_marker_begin client)
           then begin
             let stripped =
               strip_relay_profile_block client current
             in
             let backup = target ^ ".cxu-bak" in
             let backup_exists = Sys.file_exists backup in
             if
               String.trim stripped = "" && not backup_exists
             then begin
               Sys.remove target;
               lines :=
                 !lines
                 @ [ "removed generated profile " ^ target ]
             end
             else begin
               write_file ~perm:0o644 target stripped;
               lines :=
                 !lines
                 @ [ "removed " ^ relay_bin client
                     ^ " alias from " ^ target
                     ^ " (new shells run bare "
                     ^ relay_bin client ^ " again)" ]
             end;
             (* backup has served its purpose once no cxu
                block remains and the profile matches it *)
             if backup_exists then
               if
                 contains_sub stripped "# >>> cxu-relay-"
               then ()
               else if
                 (not (Sys.file_exists target))
                 || read_file backup = stripped
               then try Sys.remove backup with Sys_error _ -> ()
               else
                 lines :=
                   !lines
                   @ [ "profile backup kept: " ^ backup
                       ^ " (profile differs from it; your edits kept)" ]
           end
         end
       with exn ->
         lines :=
           !lines
           @ [ "WARNING: could not clean shell profile: "
               ^ Printexc.to_string exn ]));
  (* a plugin process cannot unalias/unset in the user's
     already-open shell; the profile function above falls
     through to the real CLI once the launcher is gone,
     and this exact line restores a pre-function shell *)
  lines :=
    !lines
    @ [ "current shell: unalias " ^ relay_bin client
        ^ " 2>/dev/null; unset -f " ^ relay_bin client
        ^ " 2>/dev/null; unset "
        ^ String.concat " " (relay_client_env_names client)
        ^ "; hash -r  (or open a new shell; bare "
        ^ relay_bin client ^ " is the original again)" ];
  !lines


let relay_export_resolve store client provider_group =
  let resolved =
    match provider_group with
    | Some (provider_name, group_name) -> (
        match find_provider store provider_name with
        | None ->
            Error
              (Printf.sprintf
                 "cxu-guide: no relay provider %s; create or pick one in /cxu-replay"
                 provider_name)
        | Some provider -> (
            match find_group provider group_name with
            | None ->
                Error
                  (Printf.sprintf
                     "cxu-guide: no group %s/%s; create or pick one in /cxu-replay"
                     provider_name group_name)
            | Some group ->
                let models = sync_models group in
                Ok
                  ( provider, group,
                    (match models with
                     | first :: _ -> first
                     | [] -> ""),
                    None )))
    | None -> current_relay store
  in
  match resolved with
  | Error _ as error -> error
  | Ok (provider, group, model, note) ->
      if provider_trashed provider then
        Error
          (Printf.sprintf
             "cxu-guide: relay %s is in trash; restore it in /cxu-replay, then run on again"
             (provider_id provider))
      else if not (group_enabled group) then
        Error
          (Printf.sprintf
             "cxu-guide: group %s/%s is disabled; enable it in /cxu-replay, then run on again"
             (provider_id provider) (group_id group))
      else if
        group_keys provider group = []
        && not (is_free_group provider group)
      then
        Error
          (Printf.sprintf
             "cxu-guide: relay %s/%s has no key yet; add a key in /cxu-replay, then run on again"
             (provider_id provider) (group_id group))
      else
        (* group never synced into opencode config (created
           but sync skipped/failed): sync now, best effort,
           the gateway route itself does not need it *)
        let note =
          let synced =
            match read_json_file (opencode_config_path ()) with
            | Some config -> (
                match get "provider" config with
                | Some providers ->
                    get (entry_id provider group) providers <> None
                | None -> false)
            | None -> false
          in
          if synced then note
          else
            match (try sync store with exn -> Error (Printexc.to_string exn)) with
            | Ok _ ->
                Some
                  (match note with
                   | Some text -> text ^ "; synced into /model"
                   | None -> "synced into /model")
            | Error _ -> note
        in
        match relay_gateway_base store provider group with
        | Error _ as error -> error
        | Ok (base, token, port) -> (
            match relay_client_path client with
            | Error _ as error -> error
            | Ok path ->
                let models =
                  let all = sync_models group in
                  if model <> "" && not (List.mem model all)
                  then model :: all
                  else all
                in
                Ok
                  ( provider, group, model, models, base, token,
                    port, path, note ))

let relay_client_preview store client provider_group =
  match relay_export_resolve store client provider_group with
  | Error _ as error -> error
  | Ok (provider, group, model, models, base, token, _port, path, note) -> (
      let protocol = group_protocol group in
      match
        relay_client_content client ~path ~base ~token ~model
          ~models ~protocol
          ~provider_id:(provider_id provider)
          ~group_id:(group_id group) ~group
      with
      | Error _ as error -> error
      | Ok (_content, snippet) ->
          Ok
            ([
               Printf.sprintf "%s %s -> %s/%s%s" client.rc_icon
                 client.rc_label (provider_id provider)
                 (group_id group)
                 (if model = "" then "" else " model " ^ model);
               "gateway: " ^ base;
             ]
            @ (match note with
               | Some text -> [ text ]
               | None -> [])
            @ [
               "writes: " ^ path
               ^ (if Sys.file_exists path then
                    " (backup: " ^ path ^ ".bak)"
                  else " (new file)");
               client.rc_note;
             ]
            @ [ "launch: " ^ relay_wrapper_path client
                ^ "  (or: "
                ^ relay_launch_command_text client ~path ~base
                    ~model ~models
                    ~provider_id:(provider_id provider)
                    ~group_id:(group_id group)
                ^ ")";
                (match relay_profile_path () with
                 | Some profile ->
                     "new shells: " ^ relay_bin client
                     ^ " alias block in " ^ profile ^ " (backup "
                     ^ profile ^ ".cxu-bak)"
                 | None ->
                     "new shells: no POSIX profile detected; use the launch command") ]
            @ (match protocol_warning client protocol with
               | Some warning -> [ warning ]
               | None -> [])
            @ [ "--- preview (token masked) ---" ]
            @ snippet))

let relay_client_on store client provider_group =
  match relay_export_resolve store client provider_group with
  | Error _ as error -> error
  | Ok (provider, group, model, models, base, token, port, path, note) -> (
      let protocol = group_protocol group in
      match
        relay_client_content client ~path ~base ~token ~model
          ~models ~protocol
          ~provider_id:(provider_id provider)
          ~group_id:(group_id group) ~group
      with
      | Error _ as error -> error
      | Ok (content, _snippet) ->
          let previous = relay_client_state client.rc_id in
          let already_on =
            match previous with
            | Some state ->
                get_bool "on" state = Some true
                && get_string "path" state = Some path
            | None -> false
          in
          let had_original =
            if already_on then
              match previous with
              | Some state ->
                  get_bool "hadOriginal" state = Some true
              | None -> false
            else Sys.file_exists path
          in
          (* backup the pre-on original exactly once; a second
             on (new relay) must not overwrite it with our own
             generated config *)
          if had_original && not already_on then
            write_file ~perm:0o600 (path ^ ".bak") (read_file path);
          write_file ~perm:0o600 path content;
          (* codex catalog beside config.toml: back up a
             pre-existing catalog once (same rule as the
             config backup), record digest so off can tell
             our file from user edits *)
          let catalog_fields, catalog_lines =
            if client.rc_id <> "codex" then ([], [])
            else
              match
                codex_catalog_content group ~model ~models
              with
              | None -> ([], [])
              | Some catalog ->
                  let catalog_path = codex_catalog_path path in
                  let previous_catalog =
                    match previous with
                    | Some state
                      when get_string "catalogPath" state
                           = Some catalog_path ->
                        Some state
                    | _ -> None
                  in
                  let catalog_had_original =
                    match previous_catalog with
                    | Some state ->
                        get_bool "catalogHadOriginal" state
                        = Some true
                    | None -> Sys.file_exists catalog_path
                  in
                  if
                    catalog_had_original
                    && previous_catalog = None
                  then
                    write_file ~perm:0o600
                      (catalog_path ^ ".bak")
                      (read_file catalog_path);
                  write_file ~perm:0o600 catalog_path catalog;
                  ( [ ("catalogPath", Json.String catalog_path);
                      ( "catalogHadOriginal",
                        Json.Bool catalog_had_original );
                      ( "catalogDigest",
                        Json.String
                          (Digest.to_hex
                             (Digest.string catalog)) ) ],
                    [ "wrote: " ^ catalog_path
                      ^ " (codex model catalog, "
                      ^ string_of_int
                          (List.length
                             (codex_catalog_models ~model
                                ~models))
                      ^ " models)" ] )
          in
          let launch_lines, launch_fields =
            relay_install_launch client ~path ~base ~token ~model
              ~models ~protocol
              ~provider_id:(provider_id provider)
              ~group_id:(group_id group) ~previous
          in
          save_relay_client_state client.rc_id
            (Some
               (Json.Object
                  ([ ("on", Json.Bool true);
                     ("path", Json.String path);
                     ("provider", Json.String (provider_id provider));
                     ("group", Json.String (group_id group));
                     ("model", Json.String model);
                     ("base", Json.String base);
                     ("port", num_int port);
                     ("hadOriginal", Json.Bool had_original);
                     ( "digest",
                       Json.String
                         (Digest.to_hex (Digest.string content)) );
                     ("at", num_int (now_ms ())) ]
                  @ launch_fields @ catalog_fields
                  @ [ ( "launchModel",
                        Json.String
                          (relay_launch_model ~model ~models) );
                      ( "models",
                        Json.String
                          (String.concat ","
                             (relay_base_models ~model ~models)) );
                      ("protocol", Json.String protocol) ])));
          Ok
            ([
               Printf.sprintf "%s %s on: %s/%s%s" client.rc_icon
                 client.rc_label (provider_id provider)
                 (group_id group)
                 (if model = "" then "" else " model " ^ model);
               "gateway: " ^ base;
             ]
            @ (match note with
               | Some text -> [ text ]
               | None -> [])
            @ [
               "wrote: " ^ path
               ^ (if had_original then
                    " (original backed up: " ^ path ^ ".bak)"
                  else " (new file)");
               client.rc_note;
               "off restores the original config";
             ]
            @ catalog_lines @ launch_lines
            @ (match protocol_warning client protocol with
               | Some warning -> [ warning ]
               | None -> [])))

let relay_client_off_config client =
  match relay_client_state client.rc_id with
  | None | Some (Json.Object []) ->
      Ok [ client.rc_icon ^ " " ^ client.rc_label ^ " already off" ]
  | Some state -> (
      match get_string "path" state with
      | None ->
          save_relay_client_state client.rc_id None;
          Ok [ client.rc_label ^ " off (stale state cleared)" ]
      | Some path ->
          let had_original =
            get_bool "hadOriginal" state = Some true
          in
          if had_original then
            if Sys.file_exists (path ^ ".bak") then begin
              write_file ~perm:0o600 path (read_file (path ^ ".bak"));
              save_relay_client_state client.rc_id None;
              Ok
                [ client.rc_icon ^ " " ^ client.rc_label
                  ^ " off: restored " ^ path ^ " from "
                  ^ path ^ ".bak" ]
            end
            else
              Error
                ("cxu: backup missing: " ^ path
               ^ ".bak; refusing to guess, config left as-is")
          else if not (Sys.file_exists path) then begin
            save_relay_client_state client.rc_id None;
            Ok [ client.rc_label ^ " off (file already gone)" ]
          end
          else
            let digest =
              Digest.to_hex (Digest.string (read_file path))
            in
            if Some digest = get_string "digest" state then begin
              Sys.remove path;
              save_relay_client_state client.rc_id None;
              Ok
                [ client.rc_icon ^ " " ^ client.rc_label
                  ^ " off: removed generated " ^ path ]
            end
            else
              Error
                ("cxu: " ^ path
               ^ " changed since on and there was no original backup; refusing to delete your edits -- remove the cxu entry manually, then run off again after deleting state file "
               ^ relay_clients_state_path ()))

(* remove/restore the codex catalog written by on; only
   called after the config restore succeeded, so a config
   still pointing at the catalog never loses it *)
let relay_remove_codex_catalog ~state =
  match state with
  | Some state -> (
      match get_string "catalogPath" state with
      | None -> []
      | Some catalog_path ->
          if get_bool "catalogHadOriginal" state = Some true
          then
            if Sys.file_exists (catalog_path ^ ".bak") then begin
              write_file ~perm:0o600 catalog_path
                (read_file (catalog_path ^ ".bak"));
              [ "restored " ^ catalog_path ^ " from "
                ^ catalog_path ^ ".bak" ]
            end
            else
              [ "WARNING: catalog backup missing: "
                ^ catalog_path ^ ".bak; catalog left as-is" ]
          else if not (Sys.file_exists catalog_path) then []
          else
            let digest =
              Digest.to_hex
                (Digest.string (read_file catalog_path))
            in
            if Some digest = get_string "catalogDigest" state
            then begin
              Sys.remove catalog_path;
              [ "removed generated " ^ catalog_path ]
            end
            else
              [ "WARNING: " ^ catalog_path
                ^ " changed since on; left as-is" ])
  | None -> []

let relay_client_off client =
  let state = relay_client_state client.rc_id in
  match relay_client_off_config client with
  | Error message ->
      Ok
        (("WARNING: " ^ message)
         :: relay_remove_launch client ~state)
  | Ok lines ->
      Ok
        (lines @ relay_remove_codex_catalog ~state
       @ relay_remove_launch client ~state)

let relay_client_status client =
  match relay_client_state client.rc_id with
  | Some state when get_bool "on" state = Some true ->
      let path = get_string_default "path" "" state in
      Ok
        ([ Printf.sprintf "%s %s on: %s/%s model %s"
            client.rc_icon client.rc_label
            (get_string_default "provider" "?" state)
            (get_string_default "group" "?" state)
            (get_string_default "model" "-" state);
          "gateway: " ^ get_string_default "base" "?" state
          ^ (match gateway_alive () with
             | Some port ->
                 Printf.sprintf " (gateway running :%d)" port
             | None ->
                 " (gateway NOT running; start opencode or cxu gateway start)");
          "config: " ^ path
          ^ (if Sys.file_exists path then "" else " (MISSING)")
          ^ (if get_bool "hadOriginal" state = Some true then
               " backup: " ^ path ^ ".bak"
             else " no original file");
          client.rc_note ]
        @ (match get_string "catalogPath" state with
           | Some catalog_path ->
               [ "catalog: " ^ catalog_path
                 ^ (if Sys.file_exists catalog_path then ""
                    else " (MISSING; run on again)") ]
           | None -> [])
        @ (let wrapper =
             get_string_default "wrapper"
               (relay_wrapper_path client) state
           in
           [ "launch: " ^ wrapper
             ^ (if Sys.file_exists wrapper then ""
                else " (MISSING; run on again)");
             "models: "
             ^ get_string_default "models" "(none fetched)" state;
             (match get_string "profile" state with
              | Some profile ->
                  "new shells: " ^ relay_bin client ^ " alias in "
                  ^ profile
                  ^ (if
                       Sys.file_exists profile
                       && contains_sub (read_file profile)
                            (relay_profile_marker_begin client)
                     then ""
                     else " (alias MISSING; run on again)")
              | None ->
                  "new shells: no profile alias; use the launch command");
             "bare " ^ relay_bin client
             ^ " in an already-open shell without the alias still uses its own login" ]))
  | _ ->
      Ok
        ([ client.rc_icon ^ " " ^ client.rc_label ^ " off";
           client.rc_note;
           "on writes the current relay into this client" ]
        @ [ "on also installs " ^ client.rc_id
            ^ "-launch + a shell alias so new shells' "
            ^ relay_bin client
            ^ " uses the gateway (no CLI login)" ])

let relay_client_command store client_id action provider_group =
  match relay_client_of_id client_id with
  | None -> Error ("cxu: unknown relay client " ^ client_id)
  | Some client -> (
      match action with
      | "on" -> relay_client_on store client provider_group
      | "preview" ->
          relay_client_preview store client provider_group
      | "off" -> relay_client_off client
      | "status" -> relay_client_status client
      | _ ->
          Error
            ("usage: /cxu-relay-" ^ client_id
           ^ " on|off|status [provider group]"))

(* /cxu-relay-setall on|off|status (user 2026-12-26):
   one shot over every named CLI the original cxu
   supports (14; generic-* env helpers excluded, and
   opencode itself excluded -- it is /cxu-replay).
   Per-client result summary: ok / skip / fail+reason;
   one failure never stops the rest. *)
let relay_setall_clients =
  List.filter
    (fun client ->
      not
        (String.length client.rc_id > 8
        && String.sub client.rc_id 0 8 = "generic-"))
    relay_clients

let relay_setall_command store action provider_group =
  match action with
  | "status" ->
      let rows =
        List.map
          (fun client ->
            match relay_client_state client.rc_id with
            | Some state when get_bool "on" state = Some true ->
                Printf.sprintf "%s %-14s on  %s/%s model %s  %s"
                  client.rc_icon client.rc_id
                  (get_string_default "provider" "?" state)
                  (get_string_default "group" "?" state)
                  (get_string_default "model" "-" state)
                  (get_string_default "path" "" state)
            | _ ->
                Printf.sprintf "%s %-14s off" client.rc_icon
                  client.rc_id)
          relay_setall_clients
      in
      let on_count =
        List.length
          (List.filter
             (fun client ->
               match relay_client_state client.rc_id with
               | Some state -> get_bool "on" state = Some true
               | None -> false)
             relay_setall_clients)
      in
      Ok
        (Printf.sprintf
           "cxu-relay-setall status: %d/%d on (opencode excluded)"
           on_count (List.length relay_setall_clients)
         :: rows)
  | "on"
    when (match relay_setall_clients with
          | first :: _ ->
              (match
                 relay_export_resolve store first provider_group
               with
               | Error _ -> true
               | Ok _ -> false)
          | [] -> false) -> (
      (* nothing usable: one guide, not 14 identical fails *)
      match relay_setall_clients with
      | first :: _ -> (
          match relay_export_resolve store first provider_group with
          | Error _ as error -> error
          | Ok _ -> assert false)
      | [] -> Error "cxu-guide: no relay clients")
  | "on" | "off" ->
      let results =
        List.map
          (fun client ->
            let already =
              match relay_client_state client.rc_id with
              | Some state -> get_bool "on" state = Some true
              | None -> false
            in
            if action = "off" && not already then begin
              let cleaned =
                relay_remove_launch client
                  ~state:(relay_client_state client.rc_id)
              in
              ( `Skip, client,
                "already off; cleaned: "
                ^ String.concat " | " cleaned )
            end
            else
              match
                (try
                   if action = "on" then
                     relay_client_on store client provider_group
                   else relay_client_off client
                 with exn -> Error (Printexc.to_string exn))
              with
              | Ok lines ->
                  ( `Ok, client,
                    match lines with
                    | first :: _ -> first
                    | [] -> "done" )
              | Error message -> (`Fail, client, message))
          relay_setall_clients
      in
      let count tag =
        List.length
          (List.filter (fun (t, _, _) -> t = tag) results)
      in
      Ok
        (Printf.sprintf
           "cxu-relay-setall %s: %d ok, %d skipped, %d failed             (of %d; opencode excluded)"
           action (count `Ok) (count `Skip) (count `Fail)
           (List.length relay_setall_clients)
         :: List.map
              (fun (tag, client, detail) ->
                Printf.sprintf "%s %s %-14s %s"
                  (match tag with
                   | `Ok -> "✓"
                   | `Skip -> "–"
                   | `Fail -> "✗")
                  client.rc_icon client.rc_id detail)
              results)
  | _ ->
      Error "usage: /cxu-relay-setall on|off|status [provider group]"

(* info-bar icons for clients currently on; capped so all 14
   clients on cannot crowd out the memory/savmtool/savm-safe/
   priten indicators sharing the same footer row *)
let relay_clients_indicator () =
  let state = relay_clients_state () in
  let icons =
    relay_clients
    |> List.filter_map (fun client ->
           match get client.rc_id state with
           | Some entry when get_bool "on" entry = Some true ->
               Some client.rc_icon
           | _ -> None)
  in
  let shown = List.filteri (fun i _ -> i < 6) icons in
  let extra = List.length icons - List.length shown in
  String.concat " " shown
  ^ if extra > 0 then " +" ^ string_of_int extra else ""


(* ---- display ---- *)

let fmt_float value =
  if value = floor value then string_of_int (int_of_float value)
  else Printf.sprintf "%g" value

let quota_text json =
  match get_float "quotaUsd" json with
  | None -> "Unlimited"
  | Some quota ->
      Printf.sprintf "$%s (used $%s)" (fmt_float quota)
        (fmt_float
           (Option.value (get_float "usedQuotaUsd" json)
              ~default:0.0))

let group_line provider group =
  let keys = group_keys provider group in
  Printf.sprintf
    "  %s [%s] %s ratio %sx weight %d priority %d quota %s \
     protocol %s/%s credential %s keys %d (%s) models %d \
     context %d"
    (group_id group)
    (get_string_default "status" "enabled" group)
    (get_string_default "kind" "text" group)
    (fmt_float
       (Option.value (get_float "groupRatio" group) ~default:1.0))
    (Option.value (get_int "weight" group) ~default:0)
    (Option.value (get_int "priority" group) ~default:0)
    (quota_text group)
    (get_string_default "responseProtocol" "-" group)
    (get_string_default "responseProtocolMode" "fixed" group)
    (get_string_default "credentialMode" "group" group)
    (List.length keys)
    (get_string_default "keyMode" "polling" group)
    (List.length (get_strings "models" group))
    (Option.value (get_int "contextWindow" group) ~default:0)

let provider_lines provider =
  let service =
    match get "serviceProvider" provider with
    | Some service -> get_string_default "name" "" service
    | None -> ""
  in
  Printf.sprintf "%s (%s) %s quota %s station %s"
    (provider_id provider)
    service
    (get_string_default "baseUrl" "" provider)
    (quota_text provider)
    (get_string_default "stationType" "third_party" provider)
  :: List.map (group_line provider) (groups_of provider)

(* ---- command dispatch (shared by tui/server/cli) ---- *)

let split_args input =
  String.split_on_char ' ' (String.trim input)
  |> List.filter (fun part -> part <> "")

let help_lines =
  [
    "cxu relay provider connector:";
    "/cxu-replay <name> <baseUrl> <apiKey> [protocol]  quick \
     create (default group, auto-fetch models, sync)";
    "/cxu-replay | /cxu-replay <provider>";
    "/cxu-replay <provider> key=value...";
    "/cxu-replay <provider> <group> [key=value...]";
    "/cxu-replay <provider> <group> key=value...";
    "/cxu-replay <provider> <group>";
    "/cxu-replay <provider> <group> add <key>... | list | clear";
    "/cxu-replay <provider> [group]  fetch upstream model list";
    "/cxu-replay | /cxu-replay  write/remove cxu-* providers in \
     opencode config";
    "/cxu-replay <provider> <group> <model>";
    "/cxu-replay <provider>";
    "/cxu-replay <path> | /cxu-replay <path>";
    "/cxu-replay [status|start|stop|on|off]  loopback      gateway: per-request key rotation/mapping/limits";
    "/cxu-replay <provider> <group> add|remove <model>...      | move <model> <group>";
    "/cxu-replay <provider> [url]  import new-api catalog:      one model group per usable_group";
    "/cxu-replay <provider> <group> <newGroup>";
    "/cxu-replay <provider> <group> remove <n|masked>... |      rotate | test";
    "/cxu-replay [n]  request log summary (gateway)";
    "/cxu-replay <provider> <group> check <command...> | rules";
    "/cxu-replay [path] [json] [refresh] [fps=N]  system \
     monitor: CPU/GPU/APP/RAM/Disk/FPS (15s cache)";
    "group fields: ratio weight priority quota context \
     protocol protocol_mode credential auth baseUrl endpoint \
     keyMode status kind tag remark requestLimit \
     requestIntervalSeconds fallback tiered_context \
     claudeCodeHeadersEnabled models keys ...";
  ]

let require_provider_any store name =
  match find_provider store name with
  | Some provider -> Ok provider
  | None -> Error ("no such provider: " ^ name)

(* default: trashed providers refuse every operation;
   restore/purge opt into [require_provider_any] and check
   the trashed state themselves *)
let require_provider store name =
  match find_provider store name with
  | Some provider when provider_trashed provider ->
      Error ("provider is in trash: " ^ name)
  | Some provider -> Ok provider
  | None -> Error ("no such provider: " ^ name)

let require_group provider name =
  match find_group provider name with
  | Some group -> Ok group
  | None ->
      Error
        ("no such group: " ^ name ^ " (provider "
        ^ provider_id provider ^ ")")

let ( let* ) = Result.bind

(* argv form: panel inputs (names/models/keys/paths with
   spaces) must not be re-split on spaces *)
(* testProvider (providerModels.ts): minimal pong request
   on the group's own wire protocol; responses relays are
   never probed through /chat/completions *)
let test_group provider group model_opt =
  let started = Unix.gettimeofday () in
  let protocol = group_protocol group in
  let base = group_base_url provider group in
  if base = "" then Error "Base URL is required"
  else
    let default_model =
      match protocol with
      | "anthropic" -> "claude-sonnet-4-5"
      | "gemini" -> "gemini-2.5-flash"
      | _ -> "gpt-4o-mini"
    in
    let model =
      match model_opt with
      | Some model when model <> "" -> model
      | _ -> (
          match get_strings "models" group with
          | first :: _ -> first
          | [] -> (
              match fetch_models provider group with
              | Ok (first :: _) -> first
              | _ -> default_model))
    in
    (* mapping resolution: plain + advanced chains decide the
       real target provider/group/model/protocol/base *)
    let provider, group, model, _advanced =
      resolve_mapping (load_store ()) provider group model
    in
    let protocol = group_protocol group in
    let base = group_base_url provider group in
    let strip_hash text =
      let text = strip_trailing_slash text in
      if Filename.check_suffix text "#" then
        strip_trailing_slash
          (String.sub text 0 (String.length text - 1))
      else text
    in
    let versioned text =
      Filename.check_suffix text "/v1beta"
      || has_version_segment text
    in
    let override = get_string "endpointPathOverride" group in
    let endpoint, body, label =
      match protocol with
      | "anthropic" ->
          ( join_relay_endpoint base
              (match override with
               | Some path when path <> "" ->
                   expand_endpoint_template path model
               | _ -> "/v1/messages"),
            Json.to_string
              (Json.Object
                 [
                   ("model", Json.String model);
                   ("max_tokens", num_int 24);
                   ( "messages",
                     Json.Array
                       [
                         Json.Object
                           [
                             ("role", Json.String "user");
                             ( "content",
                               Json.String
                                 "Reply with exactly: pong" );
                           ];
                       ] );
                 ]),
            "Anthropic Messages" )
      | "gemini" ->
          ( join_relay_endpoint base
              (expand_endpoint_template
                 (match override with
                  | Some path when path <> "" -> path
                  | _ -> "/v1beta/models/{model}:generateContent")
                 model),
            Json.to_string
              (Json.Object
                 [
                   ( "contents",
                     Json.Array
                       [
                         Json.Object
                           [
                             ("role", Json.String "user");
                             ( "parts",
                               Json.Array
                                 [
                                   Json.Object
                                     [
                                       ( "text",
                                         Json.String
                                           "Reply with exactly: \
                                            pong" );
                                     ];
                                 ] );
                           ];
                       ] );
                   ( "generationConfig",
                     Json.Object
                       [
                         ("maxOutputTokens", num_int 24);
                         ("temperature", num_int 0);
                       ] );
                 ]),
            "Gemini generateContent" )
      | "mistral" ->
          let base = strip_hash base in
          ( (match override with
             | Some path when path <> "" ->
                 join_relay_endpoint base
                   (expand_endpoint_template path model)
             | _ ->
                 if Filename.check_suffix base "/chat/completions"
                 then base
                 else if versioned base then
                   base ^ "/chat/completions"
                 else base ^ "/v1/chat/completions"),
            Json.to_string
              (Json.Object
                 [
                   ("model", Json.String model);
                   ( "messages",
                     Json.Array
                       [
                         Json.Object
                           [
                             ("role", Json.String "user");
                             ( "content",
                               Json.String
                                 "Reply with exactly: pong" );
                           ];
                       ] );
                   ("max_tokens", num_int 24);
                   ("temperature", num_int 0);
                 ]),
            "Mistral Chat" )
      | "cohere" ->
          let base = strip_hash base in
          ( (match override with
             | Some path when path <> "" ->
                 join_relay_endpoint base
                   (expand_endpoint_template path model)
             | _ ->
                 if Filename.check_suffix base "/chat" then base
                 else if Filename.check_suffix base "/v2" then
                   base ^ "/chat"
                 else base ^ "/v2/chat"),
            Json.to_string
              (Json.Object
                 [
                   ("model", Json.String model);
                   ( "messages",
                     Json.Array
                       [
                         Json.Object
                           [
                             ("role", Json.String "user");
                             ( "content",
                               Json.String
                                 "Reply with exactly: pong" );
                           ];
                       ] );
                   ("max_tokens", num_int 24);
                   ("temperature", num_int 0);
                 ]),
            "Cohere Chat" )
      | "openai" ->
          let base = strip_hash base in
          ( (if Filename.check_suffix base "/chat/completions"
             then base
             else if versioned base then base ^ "/chat/completions"
             else base ^ "/v1/chat/completions"),
            Json.to_string
              (Json.Object
                 [
                   ("model", Json.String model);
                   ( "messages",
                     Json.Array
                       [
                         Json.Object
                           [
                             ("role", Json.String "user");
                             ( "content",
                               Json.String
                                 "Reply with exactly: pong" );
                           ];
                       ] );
                   ("max_tokens", num_int 24);
                   ("temperature", num_int 0);
                 ]),
            "Chat Completions" )
      | _ ->
          let base = strip_hash base in
          ( (if Filename.check_suffix base "/responses" then base
             else if versioned base then base ^ "/responses"
             else base ^ "/v1/responses"),
            Json.to_string
              (Json.Object
                 [
                   ("model", Json.String model);
                   ( "input",
                     Json.String "Reply with exactly: pong" );
                   ("max_output_tokens", num_int 24);
                 ]),
            "Responses" )
    in
    let keys = effective_keys provider group in
    if keys = [] && local_token_missing provider group <> None
    then
      Error
        (Option.value (local_token_missing provider group)
           ~default:"no local token")
    else if
      keys = []
      && get_string_default "authType" "inherit" group <> "none"
      && not (is_free_group provider group)
    then
      Error
        "Relay provider and group have no upstream credential"
    else
      let attempts = if keys = [] then [ "" ] else keys in
      let rec try_keys = function
        | [] -> Error (label ^ " test failed: all keys failed")
        | key :: remaining -> (
            let auth, query_key = auth_headers provider group key in
            let endpoint =
              match query_key with
              | Some query_key ->
                  endpoint
                  ^ (if String.contains endpoint '?' then "&key="
                     else "?key=")
                  ^ uri_encode_component query_key
              | None -> endpoint
            in
            let headers =
              [
                ("Accept", "application/json");
                ("Content-Type", "application/json");
                ("User-Agent", "claude-cli/1.0.0 (external, cli)");
              ]
              @ auth
            in
            let attempt =
              (match
                (try
                   Ok
                     (upstream_attempt ~timeout:60 ~meth:"POST"
                        ~url:endpoint ~headers ~body)
                 with
                 | End_of_file -> Error "upstream closed"
                 | Upstream_error message -> Error message
                 | Unix.Unix_error (error, _, _) ->
                     Error (Unix.error_message error))
              with
              | Error message ->
                  Error
                    (Printf.sprintf "%s test failed: %s" label
                       message)
              | Ok up ->
                  let status = up.status in
                  let text =
                    let buf = Buffer.create 4096 in
                    let chunk = Bytes.create 4096 in
                    (try
                       while true do
                         let count =
                           read_upstream up chunk 0 4096
                         in
                         if count = 0 then raise End_of_file;
                         Buffer.add_subbytes buf chunk 0 count
                       done
                     with
                     | End_of_file -> ()
                     | Upstream_error message ->
                         Buffer.add_string buf
                           ("cxu upstream: " ^ message));
                    close_upstream up;
                    Buffer.contents buf
                  in
                  let elapsed_ms =
                    int_of_float
                      ((Unix.gettimeofday () -. started) *. 1000.)
                  in
                  if status < 200 || status >= 300 then
                    Error
                      (Printf.sprintf
                         "%s test failed: HTTP %d - %s" label
                         status
                         (String.sub text 0
                            (min 240 (String.length text))))
                  else
                    let content =
                      match Json.parse text with
                      | Ok json ->
                          let rec find_text json =
                            match json with
                            | Json.Object fields ->
                                List.find_map
                                  (fun (name, value) ->
                                    match (name, value) with
                                    | ( "text" | "output_text"
                                      | "content" ),
                                      Json.String value
                                      when String.trim value <> ""
                                      ->
                                        Some (String.trim value)
                                    | _, Json.Array items ->
                                        List.find_map find_text
                                          items
                                    | _, Json.Object _ ->
                                        find_text value
                                    | _ -> None)
                                  fields
                            | Json.Array items ->
                                List.find_map find_text items
                            | _ -> None
                          in
                          find_text json
                      | Error _ -> None
                    in
                    (match content with
                     | None ->
                         Error
                           (label
                          ^ " test returned no assistant content")
                     | Some content
                       when not
                              (contains_sub
                                 (String.lowercase_ascii content)
                                 "pong") ->
                         Error
                           (label
                          ^ " test reply did not contain pong: "
                          ^ String.sub content 0
                              (min 120 (String.length content)))
                     | Some content ->
                         Ok
                           (Printf.sprintf
                              "ok %dms %s/%s %s model %s: %s"
                              elapsed_ms (provider_id provider)
                              (group_id group) label model
                              (String.sub content 0
                                 (min 120
                                    (String.length content))))))
            in
            match attempt with
            | Ok _ as ok -> ok
            | Error _ as error ->
                if remaining = [] then error
                else try_keys remaining)
      in
      try_keys attempts

(* RELAY_PROVIDER_TEMPLATES verbatim (SettingsDrawer.tsx
   2073-2420): id, label, kind, apiFormat, baseUrl,
   nativeModels, catalogUrl, image(generations, edits,
   defaultModel, protocols, defaultProtocol) *)
let relay_provider_templates =
  [
    ("openai", "OpenAI", "responsesRelay", "responsesRelay", "https://api.openai.com/v1", "gpt-5.6-sol,gpt-5.5", "", Some (false, false, "gpt-image-2", ["openaiImages"; "openaiImageEdits"], "openaiImages"));
    ("custom", "Custom", "responsesRelay", "responsesRelay", "", "", "", None);
    ("deepseek", "DeepSeek", "openai", "openai", "https://api.deepseek.com/v1", "deepseek-chat,deepseek-reasoner", "", None);
    ("deepkey", "DeepKey", "responsesRelay", "responsesRelay", "https://deepkey.top/v1", "gpt-5.6-sol,gpt-5.5,gpt-image-2-1k,gpt-image-2-2k,gpt-image-2-4k,gpt-image-2-async,gpt-image-2-2K-async,gpt-image-2-4K-async,gemini-3-pro-image-preview,gemini-3.1-flash-image-preview,nano_banana_2,nano_banana_2-2K,nano_banana_2-4K,nano_banana_pro-1K,nano_banana_pro-2K,nano_banana_pro-4K", "https://deepkey.top/api/pricing", Some (false, false, "gpt-image-2-1k", ["openaiImages"; "openaiImageEdits"; "geminiChatCompletions"; "geminiGenerateContent"; "deepkeyAsyncVideos"], "openaiImages"));
    ("linuxdo", "Linux DO", "responsesRelay", "responsesRelay", "https://hub.linux.do/v1", "", "", None);
    ("gemini", "Gemini", "responsesRelay", "responsesRelay", "https://generativelanguage.googleapis.com/v1beta/openai", "gemini-2.5-pro,gemini-2.5-flash", "", None);
    ("anthropic", "Anthropic", "responsesRelay", "responsesRelay", "https://api.anthropic.com/v1", "claude-opus-4-6,claude-sonnet-4-5", "", None);
    ("moonshot", "Moonshot", "openai", "openai", "https://api.moonshot.cn/v1", "kimi-k2,kimi-latest", "", None);
    ("zhipu", "Zhipu", "openai", "openai", "https://open.bigmodel.cn/api/paas/v4", "glm-4.5,glm-4.5-air,glm-4-plus", "", None);
    ("minimax", "MiniMax", "openai", "openai", "https://api.minimax.chat/v1", "minimax-m1,abab6.5s-chat", "", None);
    ("mistral", "Mistral", "openai", "openai", "https://api.mistral.ai/v1", "mistral-large-latest,codestral-latest,ministral-8b-latest", "", None);
    ("nvidia", "NVIDIA", "openai", "openai", "https://integrate.api.nvidia.com/v1", "meta/llama-3.1-405b-instruct,nvidia/llama-3.1-nemotron-70b-instruct", "", None);
    ("groq", "Groq", "openai", "openai", "https://api.groq.com/openai/v1", "llama-3.3-70b-versatile,moonshotai/kimi-k2-instruct", "", None);
    ("openrouter", "OpenRouter", "openai", "openai", "https://openrouter.ai/api/v1", "openai/gpt-5,anthropic/claude-sonnet-4.5,google/gemini-2.5-pro", "", None);
    ("siliconflow", "SiliconFlow", "openai", "openai", "https://api.siliconflow.cn/v1", "deepseek-ai/DeepSeek-V3.2,Qwen/Qwen3-Coder-480B-A35B-Instruct", "", None);
    ("xai", "xAI (Grok)", "openai", "openai", "https://api.x.ai/v1", "grok-4,grok-code-fast-1", "", None);
    ("cohere", "Cohere", "openai", "openai", "https://api.cohere.com/compatibility/v1", "command-a-03-2025,command-r-plus-08-2024", "", None);
    ("together", "Together", "openai", "openai", "https://api.together.xyz/v1", "meta-llama/Llama-3.3-70B-Instruct-Turbo,Qwen/Qwen3-Coder-480B-A35B-Instruct-FP8", "", None);
    ("fireworks", "Fireworks", "openai", "openai", "https://api.fireworks.ai/inference/v1", "accounts/fireworks/models/llama-v3p1-405b-instruct,accounts/fireworks/models/qwen3-coder-480b-a35b-instruct", "", None);
    ("cerebras", "Cerebras", "openai", "openai", "https://api.cerebras.ai/v1", "llama3.1-8b,llama-4-scout-17b-16e-instruct", "", None);
    ("github-models", "GitHub Models", "openai", "openai", "https://models.github.ai/inference/v1", "openai/gpt-4.1,meta/llama-4-scout-17b-16e-instruct", "", None);
    ("huggingface", "Hugging Face", "openai", "openai", "https://router.huggingface.co/v1", "Qwen/Qwen3-Coder-480B-A35B-Instruct,meta-llama/Llama-3.3-70B-Instruct", "", None);
    ("modelscope", "ModelScope", "openai", "openai", "https://api-inference.modelscope.cn/v1", "Qwen/Qwen3-Coder-480B-A35B-Instruct,deepseek-ai/DeepSeek-V3.2", "", None);
    ("ppio", "PPIO", "openai", "openai", "https://api.ppinfra.com/v3/openai/v1", "deepseek/deepseek-v3.1,qwen/qwen3-coder", "", None);
    ("aihubmix", "AiHubMix", "openai", "openai", "https://aihubmix.com/v1", "gpt-4o,claude-sonnet-4-5,gemini-2.5-pro", "", None);
    ("dmxapi", "DMXAPI", "openai", "openai", "https://www.dmxapi.cn/v1", "gpt-4o,claude-sonnet-4-5,gemini-2.5-pro", "", None);
    ("302ai", "302.AI", "openai", "openai", "https://api.302.ai/v1", "gpt-4o,claude-sonnet-4-5,gemini-2.5-pro", "", None);
    ("baichuan", "Baichuan", "openai", "openai", "https://api.baichuan-ai.com/v1", "Baichuan4-Turbo,Baichuan4-Air", "", None);
    ("stepfun", "StepFun", "openai", "openai", "https://api.stepfun.com/v1", "step-2-mini,step-2-16k,step-1-8k", "", None);
    ("dashscope", "DashScope", "openai", "openai", "https://dashscope.aliyuncs.com/compatible-mode/v1", "qwen3-coder-plus,qwen-plus,qwen-max", "", None);
    ("perplexity", "Perplexity", "openai", "openai", "https://api.perplexity.ai/v1", "sonar-pro,sonar-reasoning-pro", "", None);
    ("yi", "LingYiWanWu", "openai", "openai", "https://api.lingyiwanwu.com/v1", "yi-large,yi-lightning", "", None);
    ("infini", "Infini", "openai", "openai", "https://cloud.infini-ai.com/maas/v1", "deepseek-v3.1,qwen3-coder", "", None);
    ("ollama", "Ollama", "ollama", "ollama", "http://localhost:11434/v1", "llama3.3,qwen3-coder", "", None);
    ("lmstudio", "LM Studio", "lmstudio", "lmstudio", "http://localhost:1234/v1", "local-model", "", None);
    ("agy-launch", "Antigravity (agy-launch)", "openai", "openai", "http://127.0.0.1:0", "gemini-4-neon,gemini-4-hydrogen,gemini-4-carbon,gemini-4-argon", "https://github.com/your-repo/agy-launch", None);
  ]

(* templateDefaultStationType / templateDefaultResponseProtocol *)
let template_station_type id =
  if List.mem id [ "deepkey"; "linuxdo"; "custom" ] then
    "third_party"
  else "official"

let template_protocol kind =
  if kind = "openai" then "openai" else "openai-response"

let template_json (id, label, kind, api_format, base_url,
                   native_models, catalog_url, image) =
  Json.Object
    ([
       ("id", Json.String id);
       ("label", Json.String label);
       ("kind", Json.String kind);
       ("apiFormat", Json.String api_format);
       ("baseUrl", Json.String base_url);
       ("nativeModels", Json.String native_models);
       ("stationType", Json.String (template_station_type id));
       ("protocol", Json.String (template_protocol kind));
     ]
    @ (if catalog_url = "" then []
       else [ ("catalogUrl", Json.String catalog_url) ])
    @
    match image with
    | None -> []
    | Some (generations, edits, default_model, protocols,
            default_protocol) ->
        [
          ( "image",
            Json.Object
              [
                ("generations", Json.Bool generations);
                ("edits", Json.Bool edits);
                ("defaultModel", Json.String default_model);
                ("protocols", strings_json protocols);
                ( "defaultProtocol",
                  Json.String default_protocol );
              ] );
        ])

(* RELAY_PROVIDER_TEMPLATE_PRIORITY: the only 8 templates
   visible in Add Channel, in this order *)
let visible_template_ids =
  [
    "openai"; "anthropic"; "gemini"; "xai"; "deepseek";
    "deepkey"; "linuxdo"; "custom";
  ]

let visible_relay_templates =
  List.filter_map
    (fun id ->
      List.find_opt
        (fun (tid, _, _, _, _, _, _, _) -> tid = id)
        relay_provider_templates)
    visible_template_ids

let template_by_id id =
  List.find_opt
    (fun (tid, _, _, _, _, _, _, _) -> tid = id)
    relay_provider_templates

(* unique group name/id: default, default-2, default-3, ...
   (checks both display name and id/slug) *)
let unique_group_name provider desired =
  let taken name =
    List.exists
      (fun group ->
        get_string_default "name" "" group = name
        || group_id group = name
        || group_id group = slug name)
      (groups_of provider)
  in
  if not (taken desired) then desired
  else
    let rec go n =
      let candidate = desired ^ "-" ^ string_of_int n in
      if taken candidate then go (n + 1) else candidate
    in
    go 2

let unique_provider_id store desired =
  let taken id =
    List.exists
      (fun provider -> provider_id provider = id)
      (providers_of store)
  in
  if not (taken desired) then desired
  else
    let rec go n =
      let candidate = desired ^ "-" ^ string_of_int n in
      if taken candidate then go (n + 1) else candidate
    in
    go 2

(* Single-transaction relay creation (quick + advanced +
   merge): assemble the whole provider/group in memory, one
   save_store, one sync. Merge preserves the existing
   provider's baseUrl/apiKey/serviceProvider/defaultModel;
   a differing draft baseUrl lands on the new group;
   nativeModels union; group name/id increment on collision.
   A same-name provider (active or trashed) merges instead
   of erroring; merging into trash restores it. *)
let create_relay_unlocked ?target_pid ~service_id ~service_name ~name
    ~base_url ~api_key ?(api_keys = []) ~protocol ~group_name ~ratio ~priority
    ~weight ~model_mapping ~status_mapping ~remark ~models
    ~capabilities () =
  let name = String.trim name in
  let base_url = strip_trailing_slash (String.trim base_url) in
  (* multi-key pool from the + / - key editor: first key is
     the provider key, the whole pool lands in the group and
     rotates per keyMode (polling default) *)
  let api_keys =
    List.fold_left
      (fun acc key ->
        let key = String.trim key in
        if key = "" || List.mem key acc then acc
        else acc @ [ key ])
      []
      (if api_keys = [] then [ api_key ] else api_keys)
  in
  let api_key =
    match api_keys with
    | first :: _ -> first
    | [] -> String.trim api_key
  in
  if name = "" then Error "Enter a channel name before creating or saving."
  else if
    not
      (String.length base_url > 7
       && (String.sub base_url 0 7 = "http://"
           || (String.length base_url > 8
               && String.sub base_url 0 8 = "https://")))
  then Error "Enter Base URL before fetching models"
  else if api_key = "" then Error "Enter API Key before fetching models"
  else if models = [] then Error "The upstream returned no models."
  else
    let models = filter_models_for_kind "text" models in
    if models = [] then
      Error "The upstream returned no text models."
    else
    let store = load_store () in
    let existing =
      match target_pid with
      | Some pid -> find_provider store pid
      | None -> find_provider store name
    in
    match (target_pid, existing) with
    | Some pid, None -> Error ("no such provider: " ^ pid)
    | _, existing ->
        let group_name =
          match existing with
          | Some provider -> unique_group_name provider group_name
          | None -> group_name
        in
        let group =
          default_group ~name:group_name ~protocol
            ~keys:api_keys
          |> set_field "models" (strings_json models)
          |> set_field "fetchedModels" (strings_json models)
          |> set_field "modelCapabilities" capabilities
          |> set_field "groupRatio" (num_float ratio)
          |> set_field "priority" (num_int priority)
          |> set_field "weight" (num_int weight)
          |> set_field "modelMapping"
               (model_mapping_json model_mapping)
          |> set_field "statusCodeMapping"
               (status_mapping_json status_mapping)
        in
        let group =
          if String.trim remark = "" then group
          else set_field "remark" (Json.String (String.trim remark)) group
        in
        let provider, merged =
          match existing with
          | Some provider ->
              let group =
                if
                  strip_trailing_slash
                    (get_string_default "baseUrl" "" provider)
                  <> base_url
                then
                  set_field "baseUrl" (Json.String base_url) group
                else group
              in
              let native =
                dedup_strings
                  (get_strings "nativeModels" provider @ models)
              in
              let provider =
                provider
                |> remove_field "trashedAt"
                |> set_field "groups"
                     (Json.Array (groups_of provider @ [ group ]))
                |> set_field "nativeModels" (strings_json native)
                |> set_field "channelMode"
                     (Json.String "advanced")
                |> set_field "updatedAt" (num_int (now_ms ()))
              in
              let provider =
                match get_string "defaultModel" provider with
                | Some model when String.trim model <> "" ->
                    provider
                | _ -> (
                    match models with
                    | first :: _ ->
                        set_field "defaultModel"
                          (Json.String first) provider
                    | [] -> provider)
              in
              (provider, true)
          | None ->
              let service_name =
                if String.trim service_name = "" then name
                else String.trim service_name
              in
              let service_id =
                if String.trim service_id = "" then
                  slug service_name
                else String.trim service_id
              in
              let provider =
                default_provider ~name
                  ~provider_name:service_name ~base_url ~api_key
                  ~protocol
              in
              let provider =
                provider
                |> set_field "id"
                     (Json.String
                        (unique_provider_id store (slug name)))
                |> set_field "serviceProvider"
                     (Json.Object
                        [
                          ("id", Json.String service_id);
                          ("name", Json.String service_name);
                        ])
                |> set_field "groups" (Json.Array [ group ])
                |> set_field "nativeModels"
                     (strings_json models)
                |> set_field "defaultModel"
                     (Json.String
                        (match models with
                         | first :: _ -> first
                         | [] -> ""))
                |> set_field "stationType"
                     (Json.String
                        (template_station_type service_id))
              in
              (provider, false)
        in
        let store =
          if merged then replace_provider store provider
          else
            with_providers store (providers_of store @ [ provider ])
        in
        (* preflight entry-id collisions before persisting, so
           a failed create leaves no partial state to retry *)
        let ids =
          List.concat_map
            (fun provider ->
              if provider_trashed provider then []
              else
                (let auto_groups =
                   List.filter
                     (fun group ->
                       group_enabled group
                       && not (group_is_image group)
                       && group_protocol group = "openai"
                       && get_strings "models" group <> [])
                     (groups_of provider)
                 in
                 if List.length auto_groups >= 2 then
                   [ "cxu-" ^ provider_id provider ^ "-auto" ]
                 else [])
                @ List.filter_map
                  (fun group ->
                    if
                      group_enabled group
                      && not (group_is_image group)
                      && sync_models group <> []
                    then Some (entry_id provider group)
                    else None)
                  (groups_of provider))
            (providers_of store)
        in
        match
          List.find_opt
            (fun id ->
              List.length
                (List.filter (fun other -> other = id) ids)
              > 1)
            ids
        with
        | Some id ->
            Error
              ("cxu sync: provider entry id collision: " ^ id)
        | None -> (
            save_store store;
            match sync store with
            | Error message ->
                Error
                  (Printf.sprintf
                     "cxu: created %s / %s but sync failed: %s"
                     (provider_id provider) (group_id group)
                     message)
            | Ok (_entries, warnings) ->
                Ok
                  ( provider_id provider,
                    group_id group,
                    Printf.sprintf
                      "cxu: %s %s / %s (%d models)"
                      (if merged then "merged into" else "created")
                      (provider_id provider) (group_id group)
                      (List.length models)
                    :: warnings ))

(* Panel quick-create is a store mutation: same lock as
   CLI writes (see with_store_lock). *)
let create_relay ?target_pid ~service_id ~service_name ~name
    ~base_url ~api_key ?(api_keys = []) ~protocol ~group_name ~ratio ~priority
    ~weight ~model_mapping ~status_mapping ~remark ~models
    ~capabilities () =
  with_store_lock (fun () ->
      create_relay_unlocked ?target_pid ~service_id ~service_name
        ~name ~base_url ~api_key ~api_keys ~protocol ~group_name ~ratio
        ~priority ~weight ~model_mapping ~status_mapping ~remark
        ~models ~capabilities ())

(* fetched-models panel apply: toggle semantics + kind
   filter + capabilities merge, one save + sync *)
let apply_fetched_models_unlocked pid gid ~selected ~fetched ~capabilities =
  let store = load_store () in
  match require_provider store pid with
  | Error _ as error -> error
  | Ok provider -> (
      match require_group provider gid with
      | Error _ as error -> error
      | Ok group ->
          if selected = [] then
            Error "Select at least one fetched model to apply"
          else
            let kind =
              get_string_default "kind" "text" group
            in
            let next =
              toggle_fetched_models ~kind
                ~current:(get_strings "models" group) ~selected
            in
            let merged_caps =
              let old =
                match get "modelCapabilities" group with
                | Some (Json.Object fields) -> fields
                | _ -> []
              in
              let fresh =
                match capabilities with
                | Json.Object fields -> fields
                | _ -> []
              in
              Json.Object
                (fresh
                @ List.filter
                    (fun (model, _) ->
                      List.mem model next
                      && not (List.mem_assoc model fresh))
                    old)
            in
            let group =
              group
              |> set_field "models" (strings_json next)
              |> set_field "fetchedModels" (strings_json fetched)
              |> set_field "modelCapabilities" merged_caps
            in
            let provider = replace_group provider group in
            let store = replace_provider store provider in
            save_store store;
            (match sync store with
             | Error message ->
                 Error
                   ("cxu: models updated but sync failed: "
                   ^ message)
             | Ok (_entries, warnings) ->
                 Ok
                   (Printf.sprintf "cxu: %s/%s now %d models" pid
                      gid (List.length next)
                   :: warnings)))

(* panel mapping save: write the JSON array directly, never
   round-trip rules through a comma/colon string (model names
   may contain both) *)
let apply_fetched_models pid gid ~selected ~fetched ~capabilities =
  with_store_lock (fun () ->
      apply_fetched_models_unlocked pid gid ~selected ~fetched
        ~capabilities)

let set_group_field_json_unlocked pid gid field value =
  let store = load_store () in
  match require_provider store pid with
  | Error _ as error -> error
  | Ok provider -> (
      match require_group provider gid with
      | Error _ as error -> error
      | Ok group ->
          let group = set_field field value group in
          let provider = replace_group provider group in
          let store = replace_provider store provider in
          save_store store;
          (match sync store with
           | Error message ->
               Error ("cxu: saved but sync failed: " ^ message)
           | Ok (_entries, warnings) ->
               Ok
                 (Printf.sprintf "cxu: %s/%s %s updated" pid gid
                    field
                 :: warnings)))

let set_group_field_json pid gid field value =
  with_store_lock (fun () ->
      set_group_field_json_unlocked pid gid field value)

let exec_args_unlocked name args =
  try
    let store = load_store () in
    match (name, args) with
    | "cxu-help", _ -> Ok help_lines
    | "cxu-list", _ ->
        let providers = active_providers store in
        if providers = [] then
          Ok [ "cxu: no providers yet, /cxu-replay <name> <baseUrl> [apiKey]" ]
        else
          Ok (List.concat_map provider_lines providers)
    | "cxu-show", [ provider_name ] ->
        let* provider = require_provider store provider_name in
        Ok
          (provider_lines provider
          @ List.concat_map
              (fun group ->
                ("  models[" ^ group_id group ^ "]: "
                ^ String.concat ", "
                    (get_strings "models" group))
                :: [
                     "  keys[" ^ group_id group ^ "]: "
                     ^ String.concat ", "
                         (List.map mask_key
                            (get_strings "keys" group));
                   ])
              (groups_of provider))
    | "cxu-add", provider_name :: base_url :: rest ->
        if
          not
            (String.length base_url > 7
             && (String.sub base_url 0 7 = "http://"
                 || (String.length base_url > 8
                     && String.sub base_url 0 8 = "https://")))
        then
          Error "baseUrl must start with http:// or https://"
        else
          (* rest: [apiKey] [protocol] [models=a,b] [service=id]
             [serviceName=name]; apiKey is required *)
          let options, positional =
            List.partition
              (fun arg ->
                String.contains arg '='
                && (let key =
                      String.sub arg 0 (String.index arg '=')
                    in
                    List.mem key
                      [ "models"; "service"; "serviceName" ]))
              rest
          in
          let option key =
            List.find_map
              (fun arg ->
                let index = String.index arg '=' in
                if String.sub arg 0 index = key then
                  Some
                    (String.sub arg (index + 1)
                       (String.length arg - index - 1))
                else None)
              options
          in
          let api_key, protocol =
            match positional with
            | [] -> ("", "openai-response")
            | [ key ] ->
                if List.mem (normalize_protocol key) protocols
                then ("", normalize_protocol key)
                else (key, "openai-response")
            | key :: protocol :: _ ->
                (key, normalize_protocol protocol)
          in
          if String.trim api_key = "" then
            Error "apiKey is required for quick create"
          else if not (List.mem protocol protocols) then
            Error
              ("unknown protocol: " ^ protocol ^ " ("
              ^ String.concat "|" protocols ^ ")")
          else
            let service_id =
              Option.value (option "service") ~default:""
            in
            let service_name =
              match option "serviceName" with
              | Some name -> name
              | None -> (
                  match template_by_id service_id with
                  | Some (_, label, _, _, _, _, _, _) -> label
                  | None -> provider_name)
            in
            let fetched =
              match option "models" with
              | Some text ->
                  let models = parse_manual_models text in
                  if models = [] then
                    Error "manual models must not be empty"
                  else Ok (models, Json.Object [])
              | None ->
                  let probe_provider =
                    default_provider ~name:provider_name
                      ~provider_name:service_name ~base_url
                      ~api_key ~protocol
                  in
                  let probe_group =
                    default_group ~name:"default" ~protocol
                      ~keys:[ api_key ]
                  in
                  (* fetch failure: nothing is persisted *)
                  fetch_models_full probe_provider probe_group
            in
            (match fetched with
             | Error message ->
                 Error ("model fetch failed, not created: " ^ message)
             | Ok (models, capabilities) -> (
                 match
                   create_relay ~service_id ~service_name
                     ~name:provider_name ~base_url ~api_key
                     ~protocol ~group_name:"default" ~ratio:1.0
                     ~priority:1 ~weight:0 ~model_mapping:[]
                     ~status_mapping:[] ~remark:"" ~models
                     ~capabilities ()
                 with
                 | Error _ as error -> error
                 | Ok (_pid, _gid, lines) -> Ok lines))
    | "cxu-remove", [ provider_name ] ->
        let* provider = require_provider store provider_name in
        let provider =
          set_field "trashedAt" (num_int (now_ms ())) provider
        in
        let store = replace_provider store provider in
        save_store store;
        let* entries, _warnings = sync store in
        Ok
          [
            "cxu: moved " ^ provider_id provider
            ^ " to trash (restore from the panel Trash), synced "
            ^ string_of_int (List.length entries) ^ " entries";
          ]
    | "cxu-restore", [ provider_name ] ->
        let* provider = require_provider_any store provider_name in
        if not (provider_trashed provider) then
          Error ("provider is not in trash: " ^ provider_name)
        else
          let provider = remove_field "trashedAt" provider in
          let store = replace_provider store provider in
          save_store store;
          let* entries, warnings = sync store in
          Ok
            (("cxu: restored " ^ provider_id provider
              ^ ", synced " ^ string_of_int (List.length entries)
              ^ " entries")
             :: warnings)
    | "cxu-purge", [ provider_name ] ->
        let* provider = require_provider_any store provider_name in
        if not (provider_trashed provider) then
          Error
            ("purge only applies to trashed providers (remove              to trash first): "
            ^ provider_name)
        else
          let store =
            with_providers store
              (List.filter
                 (fun item ->
                   provider_id item <> provider_id provider)
                 (providers_of store))
          in
          save_store store;
          let* _entries, _warnings = sync store in
          Ok [ "cxu: permanently deleted " ^ provider_id provider ]
    | "cxu-set", provider_name :: assignments
      when assignments <> [] ->
        let* provider = require_provider store provider_name in
        let* () =
          match
            List.find_map
              (fun assignment ->
                match String.index_opt assignment '=' with
                | Some index
                  when field_alias
                         (String.trim
                            (String.sub assignment 0 index))
                       = "name" ->
                    Some
                      (String.trim
                         (String.sub assignment (index + 1)
                            (String.length assignment - index - 1)))
                | _ -> None)
              assignments
          with
          | Some new_name
            when List.exists
                   (fun other ->
                     provider_id other <> provider_id provider
                     && (get_string_default "name" "" other
                         = new_name
                         || provider_id other = slug new_name))
                   (providers_of store) ->
              Error ("provider already exists: " ^ new_name)
          | _ -> Ok ()
        in
        let old_api_key =
          get_string_default "apiKey" "" provider
        in
        let* provider =
          assign_all assign_provider provider assignments
        in
        (* Quick create mirrors the key into provider.apiKey
           and the default group's pool; the pool wins at
           dispatch, so editing provider.apiKey alone used to
           change nothing. Propagate to groups whose pool is
           exactly the old mirrored single key; multi-key
           pools are left untouched. *)
        let provider =
          let new_api_key =
            get_string_default "apiKey" "" provider
          in
          if
            new_api_key <> "" && new_api_key <> old_api_key
            && old_api_key <> ""
          then
            set_field "groups"
              (Json.Array
                 (List.map
                    (fun group ->
                      if get_strings "keys" group = [ old_api_key ]
                      then
                        set_field "keys"
                          (strings_json [ new_api_key ])
                          group
                      else group)
                    (groups_of provider)))
              provider
          else provider
        in
        let provider =
          set_field "updatedAt" (num_int (now_ms ())) provider
        in
        let store = replace_provider store provider in
        save_store store;
        let* _entries, warnings = sync store in
        Ok (("cxu: updated " ^ provider_id provider) :: warnings)
    | "cxu-group-add", provider_name :: group_name :: assignments
      ->
        let* provider = require_provider store provider_name in
        if find_group provider group_name <> None then
          Error ("group already exists: " ^ group_name)
        else
          let protocol =
            match groups_of provider with
            | first :: _ ->
                get_string_default "responseProtocol"
                  "openai-response" first
            | [] -> "openai-response"
          in
          let group =
            default_group ~name:group_name ~protocol ~keys:[]
            |> set_field "priority"
                 (num_int (List.length (groups_of provider) + 1))
          in
          let* group = assign_all assign_group group assignments in
          let* () =
            if
              group_keys provider group = []
              && get_string_default "authType" "inherit" group
                 <> "none"
              && not (is_free_group provider group)
            then
              Error
                "group-add: a key is required (keys=... or                  provider apiKey; authType=none exempts)"
            else Ok ()
          in
          let provider =
            set_field "groups"
              (Json.Array (groups_of provider @ [ group ]))
              provider
          in
          let store = replace_provider store provider in
          save_store store;
          let* _entries, warnings = sync store in
          Ok
            (("cxu: group " ^ group_id group ^ " added to "
             ^ provider_id provider)
            :: warnings)
    | "cxu-group-set", provider_name :: group_name :: assignments
      when assignments <> [] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        (* Rename (name=...): the group id is derived from the
           name at creation (default_group) and entry_id /
           gateway path / fallback references all key off the
           id, so a rename must move the id too -- changing
           only the display name left the synced provider id
           cxu-<provider>-<old-group> behind. *)
        let rename_to =
          List.find_map
            (fun assignment ->
              match String.index_opt assignment '=' with
              | Some index
                when field_alias
                       (String.trim
                          (String.sub assignment 0 index))
                     = "name" ->
                  Some
                    (String.trim
                       (String.sub assignment (index + 1)
                          (String.length assignment - index - 1)))
              | _ -> None)
            assignments
        in
        let* () =
          match rename_to with
          | None -> Ok ()
          | Some "" -> Error "group name must not be empty"
          | Some new_name
            when not
                   (String.exists
                      (fun c ->
                        (c >= 'a' && c <= 'z')
                        || (c >= 'A' && c <= 'Z')
                        || (c >= '0' && c <= '9')
                        || Char.code c >= 128)
                      new_name) ->
              Error
                ("group name has no usable characters: "
                ^ new_name)
          | Some new_name when slug new_name = "auto" ->
              Error
                "group name auto is reserved (provider-wide auto entry)"
          | Some new_name
            when List.exists
                   (fun other ->
                     group_id other <> group_id group
                     && (get_string_default "name" "" other
                         = new_name
                         || group_id other = slug new_name))
                   (groups_of provider) ->
              Error ("group already exists: " ^ new_name)
          | Some _ -> Ok ()
        in
        let old_group_id = group_id group in
        let old_group_name =
          get_string_default "name" "" group
        in
        let old_entry = entry_id provider group in
        let old_keys = get_strings "keys" group in
        let* group = assign_all assign_group group assignments in
        let group =
          match rename_to with
          | None -> group
          | Some new_name ->
              group
              |> set_field "name" (Json.String new_name)
              |> set_field "id" (Json.String (slug new_name))
        in
        (* re-enabling clears the auto-ban record: a stale
           banReason would resurface as a fake ban the next
           time the group is disabled by hand *)
        let group =
          if get_string_default "status" "enabled" group = "enabled"
          then
            group |> remove_field "banReason"
            |> remove_field "bannedAt"
          else group
        in
        (* replace by the OLD id: after a rename the new id
           matches nothing yet (replace_group keys off the
           group object's own id) *)
        let provider =
          set_field "groups"
            (Json.Array
               (List.map
                  (fun item ->
                    if group_id item = old_group_id then group
                    else item)
                  (groups_of provider)))
            provider
        in
        (* keep the quick-create mirror in step: a group pool
           that was exactly [provider.apiKey] and is edited to
           a new single key updates provider.apiKey too *)
        let provider =
          match (old_keys, get_strings "keys" group) with
          | [ old ], [ new_key ]
            when old = get_string_default "apiKey" "" provider
                 && new_key <> old ->
              set_field "apiKey" (Json.String new_key) provider
          | _ -> provider
        in
        let store = replace_provider store provider in
        (* rename: point fallback references at the new id --
           same-provider groups, and other providers whose
           fallbackChannelId targets this provider *)
        let store =
          match rename_to with
          | None -> store
          | Some _ ->
              let pid = provider_id provider in
              let pname =
                get_string_default "name" "" provider
              in
              with_providers store
                (List.map
                   (fun item ->
                     let targets_this =
                       provider_id item = pid
                       || List.exists
                            (fun g ->
                              match
                                get_string "fallbackChannelId" g
                              with
                              | Some channel ->
                                  channel = pid
                                  || channel = pname
                                  || slug channel = pid
                              | None -> false)
                            (groups_of item)
                     in
                     if not targets_this then item
                     else
                       set_field "groups"
                         (Json.Array
                            (List.map
                               (fun g ->
                                 match
                                   get_string
                                     "fallbackGroupName" g
                                 with
                                 | Some ref_
                                   when ref_ = old_group_id
                                        || ref_
                                           = old_group_name ->
                                     set_field
                                       "fallbackGroupName"
                                       (Json.String
                                          (group_id group))
                                       g
                                 | _ -> g)
                               (groups_of item)))
                         item)
                   (providers_of store))
        in
        (* active model before sync: sync drops a dangling
           cxu-* model reference, so remember it and remap
           old entry -> new entry after sync instead of
           silently losing the user's selected model *)
        let active_model_before =
          match rename_to with
          | None -> None
          | Some _ -> (
              let path = opencode_config_path () in
              if not (Sys.file_exists path) then None
              else
                match Json.parse (read_file path) with
                | Ok config -> get_string "model" config
                | Error _ -> None)
        in
        save_store store;
        let* entries, warnings = sync store in
        let () =
          match active_model_before with
          | Some model
            when String.length model > String.length old_entry
                 && String.sub model 0
                      (String.length old_entry + 1)
                    = old_entry ^ "/"
                 && List.mem (entry_id provider group) entries ->
              let path = opencode_config_path () in
              (match Json.parse (read_file path) with
               | Ok config ->
                   let suffix =
                     String.sub model
                       (String.length old_entry)
                       (String.length model
                       - String.length old_entry)
                   in
                   write_file ~perm:0o600 path
                     (Json.to_string_pretty
                        (set_field "model"
                           (Json.String
                              (entry_id provider group ^ suffix))
                           config)
                     ^ "\n")
               | Error _ -> ())
          | _ -> ()
        in
        Ok
          ((match rename_to with
            | Some new_name
              when group_id group <> old_group_id ->
                Printf.sprintf
                  "cxu: group %s renamed to %s (%s); synced entry %s -> %s"
                  old_group_id new_name (group_id group)
                  old_entry (entry_id provider group)
            | _ ->
                "cxu: group " ^ group_id group ^ " updated")
          :: warnings)
    | "cxu-group-remove", [ provider_name; group_name ] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        if List.length (groups_of provider) <= 1 then
          Error "cannot remove the last group of a provider"
        else
        let provider =
          set_field "groups"
            (Json.Array
               (List.filter
                  (fun item -> group_id item <> group_id group)
                  (groups_of provider)))
            provider
        in
        let store = replace_provider store provider in
        save_store store;
        let* _entries, warnings = sync store in
        Ok
          (("cxu: group " ^ group_id group ^ " removed")
          :: warnings)
    | "cxu-keys", provider_name :: group_name :: "add" :: keys
      when keys <> [] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        let existing = dedup_strings (get_strings "keys" group) in
        let incoming = dedup_strings keys in
        let* () =
          if
            List.exists
              (fun key ->
                String.length key >= 7
                && String.sub key 4 3 = "...")
              incoming
          then
            Error "keys: masked key text cannot be saved as a key"
          else Ok ()
        in
        let merged =
          existing
          @ List.filter
              (fun key -> not (List.mem key existing))
              incoming
        in
        let group =
          set_field "keys" (strings_json merged) group
        in
        let provider = replace_group provider group in
        let store = replace_provider store provider in
        save_store store;
        let* _entries, warnings = sync store in
        Ok
          ((Printf.sprintf "cxu: %s/%s key pool now %d keys"
              (provider_id provider) (group_id group)
              (List.length merged))
          :: warnings)
    | "cxu-keys", [ provider_name; group_name; "list" ] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        Ok
          [
            Printf.sprintf "%s/%s keys (%s, effective pool): %s%s"
              (provider_id provider) (group_id group)
              (get_string_default "keyMode" "polling" group)
              (String.concat ", "
                 (List.map mask_key
                    (effective_keys provider group)))
              (match local_token_missing provider group with
               | Some message -> " (" ^ message ^ ")"
               | None ->
                   if
                     get_strings "keys" group = []
                     && effective_keys provider group <> []
                   then " (local token)"
                   else "");
          ]
    | "cxu-keys", [ provider_name; group_name; "clear" ] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        let* () =
          if
            get_string_default "authType" "inherit" group
            <> "none"
            && get_string_default "apiKey" "" provider = ""
            && not (is_free_group provider group)
          then
            Error
              "keys: a key is required (set authType=none                for a keyless group)"
          else Ok ()
        in
        let group = set_field "keys" (Json.Array []) group in
        let provider = replace_group provider group in
        let store = replace_provider store provider in
        save_store store;
        let* _entries, warnings = sync store in
        Ok ("cxu: key pool cleared" :: warnings)
    | "cxu-fetch", provider_name :: rest ->
        let* provider = require_provider store provider_name in
        let groups =
          match rest with
          | [] ->
              (* default: enabled text groups only; disabled,
                 image and catalog-managed groups are untouched *)
              Ok
                (List.filter
                   (fun group ->
                     group_enabled group
                     && not (group_is_image group)
                     && get_bool "catalogManaged" group <> Some true)
                   (groups_of provider))
          | [ group_name ] ->
              Result.map
                (fun group -> [ group ])
                (require_group provider group_name)
          | _ -> Error "usage: /cxu-replay <provider> [group]"
        in
        let* groups = groups in
        if groups = [] then
          Error "cxu-fetch: no enabled text groups to fetch"
        else
        let provider = ref provider in
        let lines = ref [] in
        let successes = ref 0 in
        let failures = ref [] in
        List.iter
          (fun group ->
            match fetch_models_full !provider group with
            | Ok (models, capabilities) ->
                let kind =
                  get_string_default "kind" "text" group
                in
                let models = filter_models_for_kind kind models in
                if models = [] then
                  failures :=
                    Printf.sprintf
                      "%s/%s: no %s models in upstream list"
                      (provider_id !provider) (group_id group) kind
                    :: !failures
                else begin
                  incr successes;
                  let merged_caps =
                    let old =
                      match get "modelCapabilities" group with
                      | Some (Json.Object fields) -> fields
                      | _ -> []
                    in
                    let fresh =
                      match capabilities with
                      | Json.Object fields -> fields
                      | _ -> []
                    in
                    Json.Object
                      (fresh
                      @ List.filter
                          (fun (model, _) ->
                            List.mem model models
                            && not (List.mem_assoc model fresh))
                          old)
                  in
                  let group =
                    group
                    |> set_field "models" (strings_json models)
                    |> set_field "fetchedModels"
                         (strings_json models)
                    |> set_field "modelCapabilities" merged_caps
                  in
                  provider := replace_group !provider group;
                  lines :=
                    Printf.sprintf "%s/%s: %d models"
                      (provider_id !provider) (group_id group)
                      (List.length models)
                    :: !lines
                end
            | Error message ->
                failures :=
                  Printf.sprintf "%s/%s: %s"
                    (provider_id !provider) (group_id group)
                    message
                  :: !failures)
          groups;
        if !successes = 0 then
          Error (String.concat "; " (List.rev !failures))
        else
          let store = replace_provider store !provider in
          save_store store;
          let* _entries, warnings = sync store in
          Ok (List.rev !lines @ List.rev !failures @ warnings)
    | "cxu-sync", _ ->
        let* entries, warnings = sync store in
        Ok
          (("cxu synced: "
           ^ if entries = [] then "(none)"
             else String.concat ", " entries)
          :: warnings)
    | "cxu-unsync", _ ->
        let* removed = unsync () in
        Ok
          [
            "cxu unsynced, removed: "
            ^ if removed = [] then "(none)"
              else String.concat ", " removed;
          ]
    | "cxu-use", [ provider_name; group_name; model ] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        let* entries, warnings = sync store in
        let entry = entry_id provider group in
        if not (List.mem entry entries) then
          Error
            (entry
           ^ " not synced (group disabled or no models)")
        else
          let path = opencode_config_path () in
          let config =
            match Json.parse (read_file path) with
            | Ok json -> json
            | Error _ -> Json.Object []
          in
          let config =
            set_field "model"
              (Json.String (entry ^ "/" ^ model))
              config
          in
          write_file ~perm:0o600 path
            (Json.to_string_pretty config ^ "\n");
          Ok
            (("cxu: model set to " ^ entry ^ "/" ^ model)
            :: warnings)
    | "cxu-export", [ path ] ->
        (* web profile.v1 carries NO plaintext keys; secrets
           only in the explicit relay-config export below *)
        let strip provider =
          let provider =
            provider
            |> set_field "apiKey" (Json.String "")
            |> set_field "apiKeyStorage" (Json.String "none")
            |> remove_field "apiKeyPreview"
          in
          set_field "groups"
            (Json.Array
               (List.map
                  (fun group ->
                    set_field "keys" (Json.Array []) group)
                  (groups_of provider)))
            provider
        in
        let profile =
          Json.Object
            [
              ( "schema",
                Json.String "codex-react-ui.profile.v1" );
              ("exportedAt", num_int (now_ms ()));
              ( "providers",
                Json.Array
                  (List.map strip (providers_of store)) );
            ]
        in
        write_file ~perm:0o600 path
          (Json.to_string_pretty profile ^ "\n");
        Ok
          [
            Printf.sprintf
              "cxu: exported %d providers to %s (profile, no                keys)"
              (List.length (providers_of store))
              path;
          ]
    | "cxu-export-keys", [ path ] ->
        let bundle =
          Json.Object
            [
              ("schema", Json.String "codex-react-ui.relay-config.v1");
              ("includesSecrets", Json.Bool true);
              ("exportedAt", num_int (now_ms ()));
              ("providers", Json.Array (providers_of store));
            ]
        in
        write_file ~perm:0o600 path
          (Json.to_string_pretty bundle ^ "\n");
        Ok
          [
            Printf.sprintf
              "cxu: exported %d providers WITH KEYS to %s -                keep this file secret"
              (List.length (providers_of store))
              path;
          ]
    | "cxu-export-backup", [ path ] ->
        (* relay-backup.v1: full providers + providerSecrets
           split out (providerStore exportRelayBackup) *)
        let secrets =
          List.filter_map
            (fun provider ->
              let key = get_string_default "apiKey" "" provider in
              if String.trim key = "" then None
              else
                Some
                  (Json.Object
                     [
                       ( "providerId",
                         Json.String (provider_id provider) );
                       ("apiKey", Json.String key);
                     ]))
            (providers_of store)
        in
        let bundle =
          Json.Object
            [
              ( "schema",
                Json.String "codex-react-ui.relay-backup.v1" );
              ("includesSecrets", Json.Bool true);
              ("exportedAt", num_int (now_ms ()));
              ("providers", Json.Array (providers_of store));
              ("providerSecrets", Json.Array secrets);
            ]
        in
        write_file ~perm:0o600 path
          (Json.to_string_pretty bundle ^ "\n");
        Ok
          [
            Printf.sprintf
              "cxu: exported backup of %d providers WITH KEYS                to %s - keep this file secret"
              (List.length (providers_of store))
              path;
          ]
    | ("cxu-import" | "cxu-import-backup"), [ path ] ->
        if not (Sys.file_exists path) then
          Error ("no such file: " ^ path)
        else
          let* json =
            match Json.parse (read_file path) with
            | Ok json -> Ok json
            | Error error -> Error (Json.error_to_string error)
          in
          (* three schemas only (providerStore importProfile /
             importRelayConfig / importRelayBackup) *)
          let schema = get_string_default "schema" "" json in
          let* kind =
            match schema with
            | "codex-react-ui.profile.v1" ->
                if name = "cxu-import-backup" then
                  Error "Unsupported relay backup schema"
                else Ok `Profile
            | "codex-react-ui.relay-config.v1" ->
                if name = "cxu-import-backup" then
                  Error "Unsupported relay backup schema"
                else if get_bool "includesSecrets" json <> Some true
                then
                  Error
                    "Relay config bundle must declare                      includesSecrets=true"
                else Ok `Relay_config
            | "codex-react-ui.relay-backup.v1" ->
                if get_bool "includesSecrets" json <> Some true
                then
                  Error
                    "Relay backup must declare                      includesSecrets=true"
                else Ok `Backup
            | _ ->
                Error
                  (if name = "cxu-import-backup" then
                     "Unsupported relay backup schema"
                   else "Unsupported import schema: " ^ schema)
          in
          let* imported =
            match get "providers" json with
            | Some (Json.Array items) -> Ok items
            | _ ->
                Error
                  (match kind with
                   | `Profile -> "UI profile is missing providers"
                   | `Relay_config ->
                       "Relay config is missing providers"
                   | `Backup -> "Relay backup is missing providers")
          in
          let* imported =
            List.fold_left
              (fun acc provider ->
                let* acc = acc in
                match provider with
                | Json.Object _ ->
                    if
                      match get "groups" provider with
                      | None | Some (Json.Array _) -> false
                      | Some _ -> true
                    then Error "Invalid provider config: groups"
                    else if
                      List.exists
                        (fun group ->
                          match group with
                          | Json.Object _ -> false
                          | _ -> true)
                        (groups_of provider)
                    then Error "Invalid provider config: groups"
                    else
                      (* normalization: trim identity fields,
                         dedupe models/keys/nativeModels,
                         default + uniquify group id/name,
                         clamp retries, drop tiny context *)
                      let trim_field field json =
                        match get_string field json with
                        | Some value ->
                            set_field field
                              (Json.String (String.trim value))
                              json
                        | None -> json
                      in
                      let provider =
                        provider
                        |> trim_field "name" |> trim_field "baseUrl"
                        |> trim_field "apiKey"
                        |> trim_field "defaultModel"
                      in
                      let provider =
                        if provider_id provider = "" then
                          set_field "id"
                            (Json.String
                               (slug
                                  (get_string_default "name"
                                     "Imported provider" provider)))
                            provider
                        else provider
                      in
                      let provider =
                        set_field "nativeModels"
                          (strings_json
                             (dedup_strings
                                (get_strings "nativeModels"
                                   provider)))
                          provider
                      in
                      let provider =
                        match get_int "streamMaxRetries" provider with
                        | Some value ->
                            set_field "streamMaxRetries"
                              (num_int (max 5 (min 100 value)))
                              provider
                        | None -> provider
                      in
                      let groups =
                        let seen = ref [] in
                        List.mapi
                          (fun index group ->
                            let group =
                              group |> trim_field "name"
                              |> trim_field "baseUrl"
                            in
                            let name =
                              let name =
                                get_string_default "name" "" group
                              in
                              if name = "" then
                                "group_"
                                ^ string_of_int (index + 1)
                              else name
                            in
                            let name =
                              let rec uniq candidate n =
                                if List.mem candidate !seen then
                                  uniq
                                    (name ^ "-"
                                    ^ string_of_int n)
                                    (n + 1)
                                else candidate
                              in
                              uniq name 2
                            in
                            seen := name :: !seen;
                            let group =
                              set_field "name" (Json.String name)
                                group
                            in
                            let group =
                              if group_id group = "" then
                                set_field "id"
                                  (Json.String (slug name)) group
                              else group
                            in
                            let group =
                              group
                              |> set_field "models"
                                   (strings_json
                                      (dedup_strings
                                         (get_strings "models"
                                            group)))
                              |> set_field "keys"
                                   (strings_json
                                      (dedup_strings
                                         (get_strings "keys"
                                            group)))
                            in
                            match get_int "contextWindow" group with
                            | Some value when value < 1024 ->
                                remove_field "contextWindow" group
                            | _ -> group)
                          (groups_of provider)
                      in
                      let provider =
                        set_field "groups" (Json.Array groups)
                          provider
                      in
                      (* duplicate provider ids in one file:
                         last wins, never two entries *)
                      let acc =
                        List.filter
                          (fun item ->
                            provider_id item <> provider_id provider)
                          acc
                      in
                      Ok (acc @ [ provider ])
                | _ -> Error "Invalid provider config")
              (Ok []) imported
          in
          (* profile files carry no keys: strip any that are
             present, then preserve local secrets only for the
             same provider id AND same baseUrl (never by name,
             which could cross-wire keys), group keys only for
             the exact group id *)
          let preserve_local provider =
            match kind with
            | `Relay_config | `Backup -> provider
            | `Profile ->
                let provider =
                  provider
                  |> set_field "apiKey" (Json.String "")
                  |> set_field "groups"
                       (Json.Array
                          (List.map
                             (fun group ->
                               set_field "keys" (Json.Array [])
                                 group)
                             (groups_of provider)))
                in
                (match
                   List.find_opt
                     (fun item ->
                       provider_id item = provider_id provider
                       && strip_trailing_slash
                            (get_string_default "baseUrl" ""
                               item)
                          = strip_trailing_slash
                              (get_string_default "baseUrl" ""
                                 provider))
                     (providers_of store)
                 with
                 | None -> provider
                 | Some existing ->
                     let provider =
                       set_field "apiKey"
                         (Json.String
                            (get_string_default "apiKey" ""
                               existing))
                         provider
                     in
                     let provider =
                       match get_int "createdAt" provider with
                       | Some _ -> provider
                       | None -> (
                           match get "createdAt" existing with
                           | Some value ->
                               set_field "createdAt" value provider
                           | None -> provider)
                     in
                     set_field "groups"
                       (Json.Array
                          (List.map
                             (fun group ->
                               match
                                 List.find_opt
                                   (fun item ->
                                     group_id item
                                     = group_id group)
                                   (groups_of existing)
                               with
                               | Some old ->
                                   set_field "keys"
                                     (strings_json
                                        (get_strings "keys" old))
                                     group
                               | None -> group)
                             (groups_of provider)))
                       provider)
          in
          let imported = List.map preserve_local imported in
          let merged =
            List.fold_left
              (fun acc provider ->
                let provider =
                  set_field "updatedAt" (num_int (now_ms ()))
                    provider
                in
                if
                  List.exists
                    (fun item ->
                      provider_id item = provider_id provider)
                    acc
                then
                  List.map
                    (fun item ->
                      if provider_id item = provider_id provider
                      then provider
                      else item)
                    acc
                else acc @ [ provider ])
              (providers_of store) imported
          in
          (* backup providerSecrets re-apply after providers *)
          let merged =
            match (kind, get "providerSecrets" json) with
            | `Backup, Some (Json.Array secrets) ->
                List.fold_left
                  (fun acc secret ->
                    let pid =
                      get_string_default "providerId" "" secret
                    in
                    let key =
                      String.trim
                        (get_string_default "apiKey" "" secret)
                    in
                    if pid = "" || key = "" then acc
                    else
                      List.map
                        (fun provider ->
                          if provider_id provider = pid then
                            set_field "apiKey" (Json.String key)
                              provider
                          else provider)
                        acc)
                  merged secrets
            | _ -> merged
          in
          let store = with_providers store merged in
          save_store store;
          (match sync store with
           | Error message ->
               Error
                 (Printf.sprintf
                    "cxu: imported %d providers (%s) but sync                      failed: %s"
                    (List.length imported) schema message)
           | Ok (_entries, warnings) ->
               Ok
                 ((Printf.sprintf
                     "cxu: imported %d providers (%s)"
                     (List.length imported) schema)
                 :: warnings))
    | "cxu-relay-client", client_id :: action :: rest -> (
        let provider_group =
          match rest with
          | [ provider_name; group_name ] ->
              Some (provider_name, group_name)
          | [] -> None
          | _ -> Some ("", "")
        in
        match provider_group with
        | Some ("", "") ->
            Error
              "usage: cxu-relay-client <cli> on|off|status|preview [provider group]"
        | _ ->
            if client_id = "setall" then
              relay_setall_command store action provider_group
            else
              relay_client_command store client_id action
                provider_group)
    | "cxu-relay-client", _ ->
        Error
          "usage: cxu-relay-client <cli> on|off|status|preview [provider group]"
    | "cxu-gateway", args -> (
        match args with
        | [] | [ "status" ] ->
            let enabled = gateway_enabled store in
            Ok
              [
                Printf.sprintf "cxu gateway: %s, %s"
                  (if enabled then "enabled" else "disabled")
                  (match gateway_alive () with
                   | Some port ->
                       Printf.sprintf "running on 127.0.0.1:%d"
                         port
                   | None -> "not running");
              ]
        | [ "start" ] ->
            let* port = ensure_gateway () in
            let* _entries, warnings = sync store in
            Ok
              ((Printf.sprintf
                  "cxu gateway running on 127.0.0.1:%d" port)
              :: warnings)
        | [ "stop" ] -> (
            match gateway_state () with
            | Some state -> (
                match get_int "pid" state with
                | Some pid ->
                    (* never kill a recycled pid: verify the
                       process really is our gateway-serve *)
                    let verified =
                      let cmdline_path =
                        Printf.sprintf "/proc/%d/cmdline" pid
                      in
                      if Sys.file_exists cmdline_path then
                        contains_sub (read_file cmdline_path)
                          "gateway-serve"
                      else
                        (* no /proc: trust a live health reply
                           on the recorded port *)
                        match get_int "port" state with
                        | Some port -> gateway_alive () = Some port
                        | None -> false
                    in
                    if not verified then begin
                      (try Sys.remove (gateway_state_path ())
                       with Sys_error _ -> ());
                      suppress_gateway_start := true;
                      let result =
                        Fun.protect
                          ~finally:(fun () ->
                            suppress_gateway_start := false)
                          (fun () -> sync store)
                      in
                      let* _entries, warnings = result in
                      Ok
                        (Printf.sprintf
                           "cxu gateway: stale state for pid %d                             removed without killing it (not a                             gateway-serve process); config                             re-synced direct"
                           pid
                         :: warnings)
                    end
                    else begin
                      (try Unix.kill pid Sys.sigterm
                       with Unix.Unix_error _ -> ());
                      (* clear state only if it still names
                         this pid *)
                      (match gateway_state () with
                       | Some current
                         when get_int "pid" current = Some pid ->
                           (try Sys.remove (gateway_state_path ())
                            with Sys_error _ -> ())
                       | _ -> ());
                      suppress_gateway_start := true;
                      let result =
                        Fun.protect
                          ~finally:(fun () ->
                            suppress_gateway_start := false)
                          (fun () -> sync store)
                      in
                      let* _entries, warnings = result in
                      Ok
                        ("cxu gateway stopped; config re-synced                           direct (run gateway start to restart)"
                         :: warnings)
                    end
                | None -> Ok [ "cxu gateway not running" ])
            | None -> Ok [ "cxu gateway not running" ])
        | [ ("on" | "off") as toggle ] ->
            let gateway =
              match get "gateway" store with
              | Some (Json.Object _ as json) -> json
              | _ -> Json.Object []
            in
            let store =
              set_field "gateway"
                (set_field "enabled"
                   (Json.Bool (toggle = "on"))
                   gateway)
                store
            in
            save_store store;
            let* _entries, warnings = sync store in
            Ok
              (("cxu gateway " ^ toggle
               ^ " (config re-synced)")
              :: warnings)
        | _ ->
            Error "usage: /cxu-replay [status|start|stop|on|off]")
    | "cxu-models", provider_name :: group_name :: action :: models
      when models <> [] -> (
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        let current = get_strings "models" group in
        match action with
        | "add" ->
            let merged =
              current
              @ List.filter
                  (fun model -> not (List.mem model current))
                  models
            in
            let group =
              set_field "models" (strings_json merged) group
            in
            let provider = replace_group provider group in
            let store = replace_provider store provider in
            save_store store;
            let* _entries, warnings = sync store in
            Ok
              ((Printf.sprintf "cxu: %s/%s now %d models"
                  (provider_id provider) (group_id group)
                  (List.length merged))
              :: warnings)
        | "remove" ->
            let kept =
              List.filter
                (fun model -> not (List.mem model models))
                current
            in
            let group =
              set_field "models" (strings_json kept) group
            in
            let provider = replace_group provider group in
            let store = replace_provider store provider in
            save_store store;
            let* _entries, warnings = sync store in
            Ok
              ((Printf.sprintf "cxu: %s/%s now %d models"
                  (provider_id provider) (group_id group)
                  (List.length kept))
              :: warnings)
        | "move" -> (
            match models with
            | model :: [ target_name ] ->
                let* target = require_group provider target_name in
                let group =
                  set_field "models"
                    (strings_json
                       (List.filter
                          (fun item -> item <> model)
                          current))
                    group
                in
                let target_models = get_strings "models" target in
                let target =
                  set_field "models"
                    (strings_json
                       (if List.mem model target_models then
                          target_models
                        else target_models @ [ model ]))
                    target
                in
                let provider = replace_group provider group in
                let provider = replace_group provider target in
                let store = replace_provider store provider in
                save_store store;
                let* _entries, warnings = sync store in
                Ok
                  ((Printf.sprintf "cxu: moved %s %s -> %s"
                      model (group_id group) (group_id target))
                  :: warnings)
            | _ ->
                Error
                  "usage: /cxu-replay <provider> <group> move \
                   <model> <targetGroup>")
        | _ ->
            Error
              "usage: /cxu-replay <provider> <group> \
               add|remove <model>... | move <model> <group>")
    | "cxu-group-clone", [ provider_name; group_name; new_name ] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        if find_group provider new_name <> None then
          Error ("group already exists: " ^ new_name)
        else
          let clone =
            group
            |> set_field "id" (Json.String (slug new_name))
            |> set_field "name" (Json.String new_name)
            |> remove_field "catalogGroupName"
            |> set_field "catalogManaged" (Json.Bool false)
          in
          let provider =
            set_field "groups"
              (Json.Array (groups_of provider @ [ clone ]))
              provider
          in
          let store = replace_provider store provider in
          save_store store;
          let* _entries, warnings = sync store in
          Ok
            (("cxu: cloned group " ^ group_id group ^ " -> "
             ^ slug new_name)
            :: warnings)
    | "cxu-catalog", provider_name :: rest ->
        (* relayCatalog.ts: fetch (no Authorization, 2MB cap,
           success=true), parse+normalize, derive one group
           per usable_group (id catalog:<name>), preview
           counts/changes, merge|replace import; the full
           capabilityCatalog is stored on the provider *)
        let* provider = require_provider store provider_name in
        let* () =
          let modes =
            List.filter
              (fun arg -> arg = "merge" || arg = "replace")
              rest
          in
          let urls =
            List.filter
              (fun arg ->
                not
                  (List.mem arg
                     [ "preview"; "merge"; "replace" ]))
              rest
          in
          if List.length modes > 1 then
            Error "cxu-catalog: choose only one of merge|replace"
          else if
            List.length
              (List.filter (fun arg -> arg = "preview") rest)
            > 1
          then Error "cxu-catalog: preview given twice"
          else if List.length urls > 1 then
            Error
              "usage: cxu-catalog <provider> [url] [preview]                [merge|replace]"
          else Ok ()
        in
        let preview = List.mem "preview" rest in
        let mode =
          if List.mem "replace" rest then "replace" else "merge"
        in
        let rest =
          List.filter
            (fun arg ->
              not (List.mem arg [ "preview"; "merge"; "replace" ]))
            rest
        in
        let explicit_url =
          match rest with [ _ ] -> true | _ -> false
        in
        let base = get_string_default "baseUrl" "" provider in
        let origin =
          let rec slash_from index count =
            if index >= String.length base then String.length base
            else if base.[index] = '/' then
              if count = 2 then index
              else slash_from (index + 1) (count + 1)
            else slash_from (index + 1) count
          in
          String.sub base 0 (slash_from 0 0)
        in
        let url =
          match rest with
          | [ url ] -> url
          | _ -> (
              match get_string "capabilityCatalogUrl" provider with
              | Some url when url <> "" -> url
              | _ -> origin ^ "/api/pricing")
        in
        let* () =
          if
            String.length url > 7
            && (String.sub url 0 7 = "http://"
                || (String.length url > 8
                    && String.sub url 0 8 = "https://"))
          then Ok ()
          else
            Error
              "catalog URL must start with http:// or https://"
        in
        let ic, oc, _ec =
          Unix.open_process_args_full "curl"
            [|
              "curl"; "-s"; "-L"; "--max-filesize"; "2097152";
              "-m"; "15"; "-K"; "-"; "-w";
              "\nCXU_HTTP_STATUS:%{http_code}";
            |]
            (Unix.environment ())
        in
        let config_escape = curl_config_escape in
        (* catalog is public: never send Authorization *)
        output_string oc
          ("header = \"Accept: application/json\"\n"
           ^ "url = \"" ^ config_escape url ^ "\"\n");
        close_out oc;
        let raw_body =
          let buf = Buffer.create 8192 in
          (try
             while true do
               Buffer.add_channel buf ic 8192
             done
           with End_of_file -> ());
          Buffer.contents buf
        in
        let status = Unix.close_process_full (ic, oc, _ec) in
        let body, http_status =
          let marker = "\nCXU_HTTP_STATUS:" in
          let rec find i =
            if i + String.length marker > String.length raw_body
            then None
            else if
              String.sub raw_body i (String.length marker)
              = marker
            then Some i
            else find (i + 1)
          in
          match find 0 with
          | Some index ->
              ( String.sub raw_body 0 index,
                int_of_string_opt
                  (String.trim
                     (String.sub raw_body
                        (index + String.length marker)
                        (String.length raw_body - index
                         - String.length marker))) )
          | None -> (raw_body, None)
        in
        if status <> Unix.WEXITED 0 then
          Error ("catalog fetch failed: " ^ redact_url url)
        else if
          match http_status with
          | Some code -> code < 200 || code >= 300
          | None -> false
        then
          Error
            (Printf.sprintf
               "Capability catalog request failed (%d)"
               (Option.value http_status ~default:0))
        else if String.length body > 2 * 1024 * 1024 then
          Error "Capability catalog response exceeds 2 MB"
        else
          let* catalog =
            match Json.parse body with
            | Ok json -> Ok json
            | Error _ ->
                Error
                  "Capability catalog response is not valid JSON"
          in
          if get_bool "success" catalog <> Some true then
            Error "Capability catalog success must be true"
          else
            let warnings = ref (get_strings "warnings" catalog) in
            let warn message = warnings := message :: !warnings in
            let canonical_endpoint value =
              match
                String.lowercase_ascii (String.trim value)
              with
              | "vidoes" -> "videos"
              | "openai-responses-compact" ->
                  "openai-response-compact"
              | "openai-responses-compaction-v2" ->
                  "openai-response-compaction-v2"
              | other -> other
            in
            let raw_models =
              match get "data" catalog with
              | Some (Json.Array items) -> Some items
              | _ -> None
            in
            (match raw_models with
             | None ->
                 Error "Capability catalog is missing data[]"
             | Some raw_models ->
                 let seen = ref [] in
                 let models =
                   List.filter_map
                     (fun model ->
                       match get_string "model_name" model with
                       | None ->
                           warn
                             "Skipped model because model_name \
                              is missing.";
                           None
                       | Some name when List.mem name !seen ->
                           warn
                             ("Skipped duplicate model_name "
                              ^ name ^ ".");
                           None
                       | Some name ->
                           seen := name :: !seen;
                           let endpoints =
                             get_strings
                               "supported_endpoint_types" model
                             |> List.map canonical_endpoint
                             |> dedup_strings
                           in
                           Some
                             (model
                              |> set_field
                                   "supported_endpoint_types"
                                   (strings_json endpoints)
                              |> set_field "enable_groups"
                                   (strings_json
                                      (dedup_strings
                                         (get_strings
                                            "enable_groups" model)))
                              |> set_field "quota_type"
                                   (num_int
                                      (if
                                         get_int "quota_type" model
                                         = Some 1
                                       then 1
                                       else 0))))
                     raw_models
                 in
                 if models = [] then
                   Error
                     "Capability catalog contains no valid models"
                 else
                   let number_fields field =
                     match get field catalog with
                     | Some (Json.Object fields) ->
                         List.filter_map
                           (fun (name, value) ->
                             match value with
                             | Json.Number text -> (
                                 match float_of_string_opt text with
                                 | Some number ->
                                     Some (name, number)
                                 | None -> None)
                             | _ -> None)
                           fields
                     | _ -> []
                   in
                   let group_ratio = ref (number_fields "group_ratio") in
                   let usable =
                     ref
                       (match get "usable_group" catalog with
                        | Some (Json.Object fields) ->
                            List.filter_map
                              (fun (name, value) ->
                                match value with
                                | Json.String text ->
                                    Some (name, text)
                                | _ -> None)
                              fields
                        | _ -> [])
                   in
                   let auto_groups =
                     dedup_strings
                       (get_strings "auto_groups" catalog)
                   in
                   let referenced =
                     List.concat_map
                       (fun model ->
                         get_strings "enable_groups" model)
                       models
                     |> dedup_strings
                   in
                   List.iter
                     (fun name ->
                       if not (List.mem_assoc name !usable) then begin
                         usable := (name, name) :: !usable;
                         warn
                           ("Group " ^ name
                            ^ " is referenced by a model but \
                               missing from usable_group.")
                       end;
                       if not (List.mem_assoc name !group_ratio)
                       then begin
                         group_ratio := (name, 1.0) :: !group_ratio;
                         warn
                           ("Group " ^ name
                            ^ " is missing group_ratio; \
                               defaulted to 1.")
                       end)
                     referenced;
                   let group_names =
                     dedup_strings
                       (List.map fst !usable
                        @ List.map fst !group_ratio @ auto_groups
                        @ referenced)
                   in
                   List.iter
                     (fun name ->
                       if not (List.mem_assoc name !usable) then
                         usable := (name, name) :: !usable;
                       if not (List.mem_assoc name !group_ratio)
                       then
                         group_ratio := (name, 1.0) :: !group_ratio;
                       if not (List.mem name referenced) then
                         warn
                           ("Group " ^ name
                            ^ " has no model membership."))
                     group_names;
                   let vendors =
                     match get "vendors" catalog with
                     | Some (Json.Array items) -> items
                     | _ ->
                         warn "vendors is missing or is not an array.";
                         []
                   in
                   let endpoints_obj =
                     match get "supported_endpoint" catalog with
                     | Some (Json.Object fields) -> fields
                     | _ -> []
                   in
                   let normalized_catalog =
                     Json.Object
                       [
                         ( "schema",
                           Json.String
                             "codex-react-ui.relay-catalog.v1" );
                         ("success", Json.Bool true);
                         ( "auto_groups",
                           strings_json auto_groups );
                         ("data", Json.Array models);
                         ( "group_ratio",
                           Json.Object
                             (List.map
                                (fun (name, ratio) ->
                                  (name, num_float ratio))
                                !group_ratio) );
                         ( "usable_group",
                           Json.Object
                             (List.map
                                (fun (name, text) ->
                                  (name, Json.String text))
                                !usable) );
                         ( "supported_endpoint",
                           Json.Object endpoints_obj );
                         ("vendors", Json.Array vendors);
                         ( "imported_at",
                           num_int
                             (Option.value
                                (get_int "imported_at" catalog)
                                ~default:(now_ms ())) );
                         ( "source_hash",
                           Json.String
                             (match
                                get_string "source_hash" catalog
                              with
                              | Some hash -> hash
                              | None ->
                                  Digest.to_hex
                                    (Digest.string body)) );
                         ( "warnings",
                           strings_json
                             (dedup_strings
                                (List.rev !warnings)) );
                       ]
                   in
                   (* deriveCatalogGroups *)
                   let imported =
                     List.mapi
                       (fun index group_name ->
                         let group_models =
                           List.filter
                             (fun model ->
                               List.mem group_name
                                 (get_strings "enable_groups"
                                    model))
                             models
                         in
                         let endpoints =
                           List.concat_map
                             (fun model ->
                               get_strings
                                 "supported_endpoint_types" model)
                             group_models
                           |> dedup_strings
                         in
                         let common =
                           match group_models with
                           | [] -> []
                           | first :: rest ->
                               List.fold_left
                                 (fun acc model ->
                                   List.filter
                                     (fun endpoint ->
                                       List.mem endpoint
                                         (get_strings
                                            "supported_endpoint_types"
                                            model))
                                     acc)
                                 (get_strings
                                    "supported_endpoint_types"
                                    first)
                                 rest
                         in
                         let common_protocols =
                           preferred_protocols group_name common
                         in
                         let union_protocols =
                           preferred_protocols group_name
                             endpoints
                         in
                         let protocol =
                           match
                             common_protocols @ union_protocols
                           with
                           | first :: _ -> first
                           | [] -> "openai-response"
                         in
                         let lower_name =
                           String.lowercase_ascii group_name
                         in
                         let image_group =
                           contains_sub lower_name "image"
                           || contains_sub lower_name "banana"
                           || contains_sub lower_name "video"
                           || (group_models <> []
                               && List.for_all
                                    (fun model ->
                                      get_int "quota_type" model
                                      = Some 1
                                      && List.exists
                                           (fun endpoint ->
                                             List.mem endpoint
                                               (get_strings
                                                  "supported_endpoint_types"
                                                  model))
                                           [
                                             "image-generation";
                                             "image-edits";
                                             "videos";
                                           ])
                                    group_models)
                         in
                         let generation =
                           List.mem "image-generation" endpoints
                           || List.mem lower_name
                                [ "gpt-image"; "gpt-image-adobe";
                                  "gpt-azure" ]
                         in
                         let edits =
                           List.mem "image-edits" endpoints
                           || List.mem lower_name
                                [ "gpt-image"; "gpt-image-adobe";
                                  "gpt-azure" ]
                         in
                         let image_config =
                           if not (generation || edits) then None
                           else
                             let default_model =
                               if
                                 List.mem lower_name
                                   [ "gpt-image";
                                     "gpt-image-adobe" ]
                               then "gpt-image-2-count"
                               else if lower_name = "gpt-azure"
                               then "gpt-image-2"
                               else
                                 Option.value
                                   (List.find_map
                                      (fun model ->
                                        if
                                          List.mem
                                            "image-generation"
                                            (get_strings
                                               "supported_endpoint_types"
                                               model)
                                        then
                                          get_string "model_name"
                                            model
                                        else None)
                                      group_models)
                                   ~default:""
                             in
                             Some
                               (Json.Object
                                  ([
                                     ( "generations",
                                       Json.Bool generation );
                                     ("edits", Json.Bool edits);
                                     ( "defaultModel",
                                       Json.String default_model );
                                     ( "protocols",
                                       strings_json
                                         ((if generation then
                                             [ "openaiImages" ]
                                           else [])
                                          @
                                          if edits then
                                            [ "openaiImageEdits" ]
                                          else []) );
                                     ( "defaultProtocol",
                                       Json.String
                                         (if generation then
                                            "openaiImages"
                                          else "openaiImageEdits") );
                                   ]
                                  @
                                  if lower_name = "gpt-image"
                                  then
                                    [
                                      ( "billing",
                                        Json.Object
                                          [
                                            ( "mode",
                                              Json.String
                                                "per_image" );
                                            ( "usdPerImage",
                                              num_float 0.08 );
                                            ( "currency",
                                              Json.String "USD" );
                                          ] );
                                    ]
                                  else if
                                    lower_name = "gpt-image-adobe"
                                  then
                                    [
                                      ( "billing",
                                        Json.Object
                                          [
                                            ( "mode",
                                              Json.String
                                                "per_image" );
                                            ( "usdPerImage",
                                              num_float 0.12 );
                                            ( "currency",
                                              Json.String "USD" );
                                          ] );
                                    ]
                                  else if lower_name = "gpt-azure"
                                  then
                                    [
                                      ( "billing",
                                        Json.Object
                                          [
                                            ( "mode",
                                              Json.String
                                                "token_multiplier" );
                                            ( "multiplier",
                                              num_float 1.2 );
                                            ( "currency",
                                              Json.String "USD" );
                                          ] );
                                      ( "availability",
                                        Json.String "constrained" );
                                    ]
                                  else []))
                         in
                         let has_text =
                           List.exists
                             (fun model ->
                               List.exists
                                 (fun endpoint ->
                                   List.mem endpoint protocols)
                                 (get_strings
                                    "supported_endpoint_types"
                                    model))
                             group_models
                         in
                         let ratio =
                           Option.value
                             (List.assoc_opt group_name
                                !group_ratio)
                             ~default:1.0
                         in
                         let fresh =
                           default_group ~name:group_name
                             ~protocol ~keys:[]
                           |> set_field "id"
                                (Json.String
                                   ("catalog:" ^ group_name))
                           |> set_field "kind"
                                (Json.String
                                   (if image_group then "image"
                                    else "text"))
                           |> set_field "capabilities"
                                (Json.Object
                                   [
                                     ( "text",
                                       Json.Bool
                                         (if image_group then
                                            false
                                          else
                                            has_text
                                            || not image_group) );
                                     ( "imageGeneration",
                                       Json.Bool
                                         (generation
                                          || image_group) );
                                     ( "imageEdits",
                                       Json.Bool
                                         (edits || image_group) );
                                   ])
                           |> set_field "responseProtocolMode"
                                (Json.String
                                   (if
                                      common_protocols <> []
                                      || group_models = []
                                    then "fixed"
                                    else "model_auto"))
                           |> set_field "groupRatio"
                                (num_float ratio)
                           |> set_field "priority"
                                (num_int (index + 1))
                           |> set_field "models"
                                (strings_json
                                   (List.filter_map
                                      (fun model ->
                                        get_string "model_name"
                                          model)
                                      group_models))
                           |> set_field "supportedEndpointTypes"
                                (strings_json endpoints)
                           |> set_field "catalogGroupName"
                                (Json.String group_name)
                           |> set_field "catalogManaged"
                                (Json.Bool true)
                           |> set_field "credentialMode"
                                (Json.String "provider")
                           |> set_field "autoBan" (Json.Bool true)
                           |> set_field "remark"
                                (Json.String
                                   (Option.value
                                      (List.assoc_opt group_name
                                         !usable)
                                      ~default:group_name))
                         in
                         let fresh =
                           match image_config with
                           | Some config ->
                               set_field "image" config fresh
                           | None -> fresh
                         in
                         let existing =
                           (* only catalog-managed groups are
                              replaced; a manual same-name group
                              is never hijacked *)
                           List.find_opt
                             (fun group ->
                               get_bool "catalogManaged" group
                               = Some true
                               && (get_string "catalogGroupName"
                                     group
                                   = Some group_name
                                   || group_id group
                                      = "catalog:" ^ group_name))
                             (groups_of provider)
                         in
                         match existing with
                         | None -> fresh
                         | Some existing ->
                             List.fold_left
                               (fun acc field ->
                                 match get field existing with
                                 | Some value ->
                                     set_field field value acc
                                 | None -> acc)
                               (set_field "id"
                                  (Json.String
                                     (group_id existing))
                                  fresh)
                               [
                                 "status"; "quotaUsd";
                                 "usedQuotaUsd"; "priority";
                                 "weight"; "keyMode"; "keys";
                                 "credentialMode";
                                 "endpointPathOverride";
                                 "modelMapping";
                                 "advancedModelMapping";
                                 "statusCodeMapping"; "tag";
                                 "requestLimit";
                                 "requestIntervalSeconds";
                                 "contextWindow";
                                 "enableFallback";
                                 "fallbackChannelId";
                                 "fallbackGroupName";
                                 "enableTieredContext";
                                 "tieredContextRatios"; "baseUrl";
                                 "authType"; "responseProtocol";
                                 "responseProtocolMode"; "image";
                                 "capabilities"; "autoBan";
                                 "claudeCodeHeadersEnabled";
                                 "claudeCodeVersion";
                                 "promptCacheRouting";
                                 "commandBlacklistEnabled";
                                 "commandBlacklist";
                                 "networkAllowlist";
                               ])
                       group_names
                   in
                   let existing_groups = groups_of provider in
                   let incoming_names = group_names in
                   let catalog_existing name =
                     List.find_opt
                       (fun group ->
                         get_bool "catalogManaged" group
                         = Some true
                         && (get_string "catalogGroupName" group
                             = Some name
                             || group_id group
                                = "catalog:" ^ name))
                       existing_groups
                   in
                   let add_count =
                     List.length
                       (List.filter
                          (fun name ->
                            catalog_existing name = None)
                          incoming_names)
                   in
                   let unchanged_count =
                     List.length
                       (List.filter
                          (fun group ->
                            match
                              catalog_existing
                                (get_string_default "name" ""
                                   group)
                            with
                            | None -> false
                            | Some old ->
                                get_strings "models" old
                                = get_strings "models" group
                                && get_float "groupRatio" old
                                   = get_float "groupRatio" group
                                && get_string_default "kind" ""
                                     old
                                   = get_string_default "kind"
                                       "" group
                                && get_strings
                                     "supportedEndpointTypes" old
                                   = get_strings
                                       "supportedEndpointTypes"
                                       group)
                          imported)
                   in
                   let remove_count =
                     List.length
                       (List.filter
                          (fun group ->
                            get_bool "catalogManaged" group
                            = Some true
                            && not
                                 (List.mem
                                    (Option.value
                                       (get_string
                                          "catalogGroupName" group)
                                       ~default:
                                         (get_string_default
                                            "name" "" group))
                                    incoming_names))
                          existing_groups)
                   in
                   let update_count =
                     List.length incoming_names - add_count
                     - unchanged_count
                   in
                   if preview then
                     Ok
                       ([
                         Printf.sprintf
                           "cxu catalog preview %s: %d models, \
                            %d groups, %d vendors, %d endpoints; \
                            add %d update %d remove %d unchanged \
                            %d (%s)"
                           (provider_id provider)
                           (List.length models)
                           (List.length imported)
                           (List.length vendors)
                           (List.length endpoints_obj) add_count
                           update_count remove_count
                           unchanged_count
                           (String.concat ", " group_names);
                       ]
                       @ List.map
                           (fun warning -> "warning: " ^ warning)
                           (dedup_strings (List.rev !warnings)))
                   else
                     let kept =
                       List.filter
                         (fun group ->
                           if
                             get_bool "catalogManaged" group
                             <> Some true
                           then true
                           else
                             let name =
                               Option.value
                                 (get_string "catalogGroupName"
                                    group)
                                 ~default:
                                   (get_string_default "name" ""
                                      group)
                             in
                             if List.mem name incoming_names then
                               false
                             else if mode = "replace" then false
                             else true)
                         existing_groups
                     in
                     let provider =
                       provider
                       |> set_field "groups"
                            (Json.Array (kept @ imported))
                       |> set_field "capabilityCatalog"
                            normalized_catalog
                       |> set_field "nativeModels"
                            (strings_json
                               (dedup_strings
                                  (get_strings "nativeModels"
                                     provider
                                  @ List.filter_map
                                      (fun model ->
                                        get_string "model_name"
                                          model)
                                      models)))
                       |> set_field "channelMode"
                            (Json.String "advanced")
                       |> set_field "updatedAt"
                            (num_int (now_ms ()))
                     in
                     (* a one-time explicit URL is not persisted *)
                     let provider =
                       if explicit_url then provider
                       else
                         set_field "capabilityCatalogUrl"
                           (Json.String url) provider
                     in
                     let store = replace_provider store provider in
                     save_store store;
                     let* _entries, sync_warnings = sync store in
                     Ok
                       ((Printf.sprintf
                           "cxu: catalog %s -> %d model groups, \
                            %d models, %d vendors, %d endpoints \
                            (%s, %s)"
                           (provider_id provider)
                           (List.length imported)
                           (List.length models)
                           (List.length vendors)
                           (List.length endpoints_obj) mode
                           (String.concat ", " group_names))
                        :: List.map
                             (fun warning ->
                               "warning: " ^ warning)
                             (dedup_strings (List.rev !warnings))
                        @ sync_warnings))
    | "cxu-blacklist",
      provider_name :: group_name :: "check" :: command_parts ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        let command = String.concat " " command_parts in
        if command = "" then
          Error
            "usage: /cxu-replay <provider> <group> check \
             <command...>"
        else
          Ok
            (match blacklist_inspect group command with
             | Some (rule_id, rule, category) ->
                 [
                   Printf.sprintf
                     "blocked [%s] %s (%s): %s" rule_id rule
                     category command;
                 ]
             | None -> [ "allowed: " ^ command ])
    | "cxu-blacklist", [ provider_name; group_name; "rules" ] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        Ok
          (Printf.sprintf
             "command blacklist %s (provider %s group %s)"
             (if
                get_bool "commandBlacklistEnabled" group
                = Some false
              then "disabled"
              else "enabled")
             provider_name group_name
           :: List.map
                (fun (rule_id, rule, category, _) ->
                  Printf.sprintf "  [%s] %s (%s)" rule_id rule
                    category)
                blacklist_rules
           @ [
               "custom fragments: "
               ^ (match get_strings "commandBlacklist" group with
                  | [] -> "(none)"
                  | fragments -> String.concat ", " fragments);
               "network allowlist: "
               ^ (match get_strings "networkAllowlist" group with
                  | [] -> "(none; private hosts only)"
                  | entries -> String.concat ", " entries);
             ])
    | "cxu-test", provider_name :: rest ->
        let* provider = require_provider store provider_name in
        let* targets =
          match rest with
          | [] ->
              Ok
                (List.filter
                   (fun group ->
                     group_enabled group
                     && not (group_is_image group))
                   (groups_of provider)
                |> List.map (fun group -> (group, None)))
          | [ group_name ] ->
              Result.map
                (fun group -> [ (group, None) ])
                (require_group provider group_name)
          | [ group_name; model ] ->
              Result.map
                (fun group -> [ (group, Some model) ])
                (require_group provider group_name)
          | _ ->
              Error "usage: cxu-test <provider> [group] [model]"
        in
        if targets = [] then
          Error "cxu-test: no enabled text groups"
        else
          let results =
            List.map
              (fun (group, model) ->
                match test_group provider group model with
                | Ok line -> (true, line)
                | Error message ->
                    ( false,
                      Printf.sprintf "FAIL %s/%s %s"
                        (provider_id provider) (group_id group)
                        message ))
              targets
          in
          if List.exists fst results then
            Ok (List.map snd results)
          else Error (String.concat "\n" (List.map snd results))
    | "cxu-templates", rest -> (
        match rest with
        | [ "json" ] ->
            Ok
              [
                Json.to_string
                  (Json.Array
                     (List.map template_json
                        relay_provider_templates));
              ]
        | [ id ] -> (
            match
              List.find_opt
                (fun (tid, _, _, _, _, _, _, _) -> tid = id)
                relay_provider_templates
            with
            | Some template ->
                Ok [ Json.to_string_pretty (template_json template) ]
            | None -> Error ("no such template: " ^ id))
        | [] ->
            Ok
              (List.map
                 (fun (id, label, kind, _, base_url, native,
                       catalog_url, _) ->
                   Printf.sprintf "%s\t%s\t%s\t%s\t%s\t%s\t%s"
                     id label kind base_url
                     (template_station_type id) catalog_url
                     native)
                 relay_provider_templates)
        | _ -> Error "usage: cxu-templates [json|<id>]")
    | "cxu-console", rest -> Cxu_console.exec rest
    | "cxu-stats", rest -> (
        (* [n] recent count, a RangeTabs key
           (all|month|week|day rolling window), or
           analytics --from/--to local dates; range key
           and dates are separate reference views, not
           combined. No filter keeps the whole log. *)
        let rec parse limit range start_date end_date = function
          | [] -> Ok (limit, range, start_date, end_date)
          | "--from" :: date :: rest ->
              parse limit range (Some date) end_date rest
          | "--to" :: date :: rest ->
              parse limit range start_date (Some date) rest
          | token :: rest -> (
              match stats_range_days token with
              | Some _ -> parse limit (Some token) start_date end_date rest
              | None -> (
                  match int_of_string_opt token with
                  | Some count ->
                      parse count range start_date end_date rest
                  | None ->
                      Error
                        "usage: cxu stats [n] \
                         [all|month|week|day] [--from \
                         YYYY-MM-DD] [--to YYYY-MM-DD]"))
        in
        match parse 20 None None None rest with
        | Error _ as error -> error
        | Ok (_, Some _, Some _, _)
        | Ok (_, Some _, _, Some _) ->
            Error
              "usage: cxu stats range key and --from/--to \
               cannot be combined"
        | Ok (limit, range, start_date, end_date) ->
        let bounds, range_label =
          let now = float_of_int (now_ms ()) in
          match (range, start_date, end_date) with
          | Some key, _, _ ->
              let days =
                Option.value (stats_range_days key) ~default:365
              in
              ( Some
                  (now -. (float_of_int days *. stats_day_ms),
                   Float.infinity),
                Printf.sprintf " (range %s, last %dd)" key days )
          | None, None, None -> (None, "")
          | None, _, _ ->
              ( Some
                  (stats_analytics_bounds ~now_ms:now ~start_date
                     ~end_date),
                Printf.sprintf " (%s..%s)"
                  (Option.value start_date ~default:"")
                  (Option.value end_date ~default:"") )
        in
        let path = stats_path () in
        if not (Sys.file_exists path) then
          Ok [ "cxu: no requests logged yet" ]
        else
          let all_lines =
            read_file path |> String.split_on_char '\n'
            |> List.filter (fun line -> String.trim line <> "")
          in
          let lines, excluded =
            match bounds with
            | None -> (all_lines, 0)
            | Some (start_ms, end_ms) ->
                List.fold_right
                  (fun line (kept, excluded) ->
                    match Json.parse line with
                    | Ok json
                      when stats_entry_in_bounds ~start_ms ~end_ms
                             json ->
                        (line :: kept, excluded)
                    | Ok json
                      when get_float "at" json = None ->
                        (kept, excluded + 1)
                    | _ -> (kept, excluded))
                  all_lines ([], 0)
          in
          let total = List.length lines in
          let by_group = Hashtbl.create 16 in
          let entries = ref [] in
          List.iter
            (fun line ->
              match Json.parse line with
              | Ok json ->
                  entries := json :: !entries;
                  let key =
                    get_string_default "provider" "?" json
                    ^ "/"
                    ^ get_string_default "group" "?" json
                  in
                  let count, errors, ms, in_tok, out_tok, cost,
                      client_errors, server_errors =
                    Hashtbl.find_opt by_group key
                    |> Option.value
                         ~default:(0, 0, 0, 0, 0, 0.0, 0, 0)
                  in
                  let status =
                    Option.value (get_int "status" json)
                      ~default:0
                  in
                  Hashtbl.replace by_group key
                    ( count + 1,
                      errors
                      + (if status >= 200 && status < 300 then 0
                         else 1),
                      (* graded below: 4xx client / 5xx+ server;
                         success rate counts 2xx only *)
                      ms
                      + Option.value (get_int "ms" json)
                          ~default:0,
                      in_tok
                      + Option.value
                          (get_int "inputTokens" json)
                          ~default:0,
                      out_tok
                      + Option.value
                          (get_int "outputTokens" json)
                          ~default:0,
                      cost
                      +. Option.value (get_float "costUsd" json)
                          ~default:0.0,
                      client_errors
                      + (if status >= 400 && status < 500 then 1
                         else 0),
                      server_errors
                      + (if status >= 500 || status = 0 then 1
                         else 0) )
              | Error _ -> ())
            lines;
          let summary =
            Hashtbl.fold
              (fun key
                   ( count, errors, ms, in_tok, out_tok, cost,
                     client_errors, server_errors )
                   acc ->
                Printf.sprintf
                  "%s: %d requests, %.1f%% success (2xx), %d \
                   client errors (4xx), %d server errors (5xx), \
                   avg %dms, tokens %s in / %s out, cost %s"
                  key count
                  (if count = 0 then 100.0
                   else
                     100.0
                     *. float_of_int (count - errors)
                     /. float_of_int count)
                  client_errors server_errors
                  (if count = 0 then 0 else ms / count)
                  (stats_format_count (float_of_int in_tok))
                  (stats_format_count (float_of_int out_tok))
                  (stats_format_money cost)
                :: acc)
              by_group []
            |> List.sort String.compare
          in
          let recent =
            lines
            |> List.filteri (fun index _ ->
                   index >= total - limit)
            |> List.map (fun line ->
                   match Json.parse line with
                   | Ok json ->
                       Printf.sprintf "%s/%s %s key %s -> %d \
                                       (%dms)"
                         (get_string_default "provider" "?" json)
                         (get_string_default "group" "?" json)
                         (get_string_default "model" "?" json)
                         (get_string_default "key" "?" json)
                         (Option.value (get_int "status" json)
                            ~default:0)
                         (Option.value (get_int "ms" json)
                            ~default:0)
                   | Error _ -> line)
          in
          Ok
            ((Printf.sprintf "cxu requests: %d total%s" total
                range_label)
            :: (if excluded > 0 then
                  [
                    Printf.sprintf
                      "(%d requests without timestamp excluded \
                       by range)"
                      excluded;
                  ]
                else [])
            @ summary
            @ stats_chart_lines (List.rev !entries)
            @ ("recent:" :: recent)))
    | "cxu-stats-reset", _ ->
        let path = stats_path () in
        if Sys.file_exists path then Sys.remove path;
        Ok [ "cxu: request stats reset" ]
    | "cxu-keys", [ provider_name; group_name; "rotate" ] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        (* preview only: rotate must not advance the cursor *)
        let attempts = key_attempts ~advance:false provider group in
        if attempts = [] then
          Error
            (match local_token_missing provider group with
             | Some message -> message
             | None ->
                 "cxu: no keys in pool (key required;                   authType=none exempts)")
        else
          Ok
            [
              Printf.sprintf
                "cxu: %s/%s next key %s (%s, %d in pool)"
                (provider_id provider) (group_id group)
                (mask_key (List.hd attempts))
                (get_string_default "keyMode" "polling" group)
                (List.length (effective_keys provider group));
            ]
    | "cxu-keys", provider_name :: group_name :: "remove" :: targets
      when targets <> [] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        let keys = get_strings "keys" group in
        let kept =
          List.filteri
            (fun index key ->
              not
                (List.mem (string_of_int (index + 1)) targets
                || List.mem (mask_key key) targets
                || List.mem key targets))
            keys
        in
        let group =
          set_field "keys" (strings_json (dedup_strings kept)) group
        in
        let provider = replace_group provider group in
        let store = replace_provider store provider in
        save_store store;
        let* _entries, warnings = sync store in
        Ok
          (Printf.sprintf "cxu: %s/%s key pool now %d keys"
             (provider_id provider) (group_id group)
             (List.length (dedup_strings kept))
           :: warnings)
    | "cxu-keys", [ provider_name; group_name; "test" ] ->
        let* provider = require_provider store provider_name in
        let* group = require_group provider group_name in
        let keys = group_keys provider group in
        if keys = [] then Error "cxu: no keys in pool to test"
        else
          (* real pong per key (not /models, which many relays
             answer for invalid keys) *)
          let results =
            List.map
              (fun key ->
                let probe =
                  set_field "keys" (strings_json [ key ]) group
                  |> set_field "credentialMode"
                       (Json.String "group")
                in
                match test_group provider probe None with
                | Ok line ->
                    (true, mask_key key ^ " ok (pong) " ^ line)
                | Error message ->
                    (false, mask_key key ^ " FAIL (" ^ message ^ ")"))
              keys
          in
          if List.exists fst results then
            Ok (List.map snd results)
          else Error (String.concat "\n" (List.map snd results))
    | _ -> Error ("usage:\n" ^ String.concat "\n" help_lines)
  with
  | Failure message -> Error message
  | Sys_error message -> Error message

(* CLI/TUI store mutations run whole-command under the
   store lock: handlers load the store once at entry and
   save it back, so locking only the save would still lose
   a gateway usage/auto-ban update that landed between the
   load and the save. Pure reads and upstream probes
   (test/keys-test/blacklist check) stay unlocked so a slow
   relay cannot stall gateway accounting; add/fetch/catalog
   fetch upstream while locked, which bounds the stall by
   the fetch deadline and keeps their save atomic. *)
let exec_args name args =
  let read_only =
    match (name, args) with
    | ( ( "cxu-help" | "cxu-list" | "cxu-show" | "cxu-stats"
        | "cxu-export" | "cxu-export-keys" | "cxu-export-backup"
        | "cxu-templates" | "cxu-console" | "cxu-test" ),
        _ ) ->
        true
    | "cxu-keys", [ _; _; ("list" | "test") ] -> true
    | "cxu-blacklist", _ :: _ :: "check" :: _ -> true
    | "cxu-blacklist", [ _; _; "rules" ] -> true
    | "cxu-gateway", ([] | [ "status" ]) -> true
    | _ -> false
  in
  try
    if read_only then exec_args_unlocked name args
    else with_store_lock (fun () -> exec_args_unlocked name args)
  with Failure message -> Error message

let exec name input = exec_args name (split_args input)

let command_names =
  [
    ("cxu-add", "Quick create relay provider (name baseUrl apiKey [protocol] [models=a,b] [service=id])");
    ("cxu-list", "List relay providers and groups");
    ("cxu-show", "Show one relay provider");
    ("cxu-set", "Set provider fields key=value");
    ("cxu-group-add", "Add a group to a provider");
    ("cxu-group-set", "Set group fields key=value");
    ("cxu-group-remove", "Remove a group");
    ("cxu-keys", "Manage group key rotation pool");
    ("cxu-fetch", "Fetch upstream model list into group(s)");
    ("cxu-sync", "Sync cxu-* providers into opencode config");
    ("cxu-unsync", "Remove cxu-* providers from opencode config");
    ("cxu-use", "Set active model to provider/group/model");
    ("cxu-remove", "Move a relay provider to trash");
    ("cxu-restore", "Restore a trashed relay provider");
    ("cxu-purge", "Permanently delete a relay provider");
    ("cxu-stats-reset", "Reset gateway request statistics");
    ("cxu-export", "Export providers profile JSON (no keys)");
    ("cxu-export-keys", "Export relay config WITH keys (secret)");
    ("cxu-import", "Import profile/relay-config/backup JSON");
    ("cxu-export-backup", "Export relay backup WITH keys (secret)");
    ("cxu-import-backup", "Import relay backup JSON");
    ("cxu-gateway", "Loopback gateway status/start/stop/on/off");
    ("cxu-relay-client", "External CLI relay on/off/status/preview (codex claude codebuddy agy pi meta grok mini cline command-code copilot kilo kiro auggie)");
    ("cxu-models", "Add/remove/move models in a group");
    ("cxu-catalog", "Import new-api catalog as model groups");
    ("cxu-group-clone", "Clone a group with all details");
    ("cxu-stats", "Gateway request statistics");
    ("cxu-blacklist", "Command blacklist check/rules for a group");
    ("cxu-console", "System monitor CPU/GPU/APP/RAM/Disk/FPS");
    ("cxu-test", "Test provider/group with a real pong request");
    ("cxu-templates", "List 36 relay provider templates");
    ("cxu-help", "cxu command help");
  ]

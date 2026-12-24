(* Config file loading, mirroring opencode packages/core/src/config.ts
   (load / loadFile / loadDirectory / parseInfo), config/variable.ts
   ({env:VAR} and {file:path} substitution) and the legacy half of
   config/normalize.ts. Linux only: no macOS MDM preferences, no
   Windows registry, no watching. Wellknown/integration documents
   are built by the caller (cli.ml) and spliced into the entry
   list after managed policies, as in the original. The project
   overlay (config/discovery.ts overlay)
   loads after the repo project directories when the
   project_overlay flag resolves on from everything but itself.

   Entry order, lowest to highest priority, as in the original:
   managed policies (system directory, reversed), global directory,
   explicit file, direct files (far to near), project .opencode
   directories (far to near), inline content, managed settings
   (system directory without policies). *)

type entry =
  | Document of { path : string option; info : Config.t }
  | Directory of string
  (* ConfigIntegration.Document (config/integration.ts): Console
     document carrying organization for policy messages. *)
  | Integration of {
      integration_id : string;
      organization : string option;
      info : Config.t;
    }
  (* ConfigIntegration.WellKnownDocument: a document a well-known
     origin delivers; integration_id is the origin, so
     integration.use decides its providers by origin. *)
  | Wellknown of { integration_id : string; info : Config.t }

let entry_info = function
  | Document { info; _ } -> Some info
  | Integration { info; _ } -> Some info
  | Wellknown { info; _ } -> Some info
  | Directory _ -> None

(* ConfigIntegration.suppliers: the well-known origin whose
   document last defines each provider. *)
let suppliers entries =
  List.fold_left
    (fun acc entry ->
      match entry with
      | Wellknown { integration_id; info } ->
          List.fold_left
            (fun acc (provider_id, _) ->
              (provider_id, integration_id) :: List.remove_assoc provider_id acc)
            acc
            (Option.value info.Config.providers ~default:[])
      | _ -> acc)
    [] entries

(* par186 dual-serve: config numbers decode as JS doubles.
   Schema.Number is finite, Schema.Int is a safe integer, and
   verbatim body values print the way JSON.stringify prints the
   parsed double (1e400 becomes null, 9007199254740993 prints
   9007199254740992, 1e3 prints 1000). *)
let max_safe_integer = 9007199254740991.

let finite_number = function
  | Json.Number text -> (
      match float_of_string_opt text with
      | Some value when Float.is_finite value -> Some value
      | _ -> None)
  | _ -> None

let safe_int_number value =
  match finite_number value with
  | Some n -> Float.is_integer n && abs_float n <= max_safe_integer
  | None -> false

let positive_safe_int_number value =
  match finite_number value with
  | Some n -> n > 0. && Float.is_integer n && n <= max_safe_integer
  | None -> false

let js_number_text value =
  if value = 0. then "0"
  else
    (* Shortest decimal that round-trips, as digits + exponent. *)
    let rec shortest prec =
      let text = Printf.sprintf "%.*e" prec value in
      if float_of_string text = value || prec >= 17 then text
      else shortest (prec + 1)
    in
    let text = shortest 0 in
    let mantissa, exponent =
      match String.split_on_char 'e' text with
      | [ m; e ] -> (m, int_of_string e)
      | _ -> (text, 0)
    in
    let sign, mantissa =
      if String.length mantissa > 0 && mantissa.[0] = '-' then
        ("-", String.sub mantissa 1 (String.length mantissa - 1))
      else ("", mantissa)
    in
    let digits =
      String.concat "" (String.split_on_char '.' mantissa)
    in
    let digits =
      let rec strip d =
        if String.length d > 1 && d.[String.length d - 1] = '0' then
          strip (String.sub d 0 (String.length d - 1))
        else d
      in
      strip digits
    in
    let ndigits = String.length digits in
    (* value = digits * 10^(exponent - ndigits + 1) *)
    if exponent >= 21 || exponent <= -7 then
      let mantissa =
        if ndigits = 1 then digits
        else
          String.sub digits 0 1 ^ "." ^ String.sub digits 1 (ndigits - 1)
      in
      Printf.sprintf "%s%se%s%d" sign mantissa
        (if exponent >= 0 then "+" else "-")
        (abs exponent)
    else if exponent >= ndigits - 1 then
      sign ^ digits ^ String.make (exponent - ndigits + 1) '0'
    else if exponent >= 0 then
      sign
      ^ String.sub digits 0 (exponent + 1)
      ^ "."
      ^ String.sub digits (exponent + 1) (ndigits - exponent - 1)
    else sign ^ "0." ^ String.make (-exponent - 1) '0' ^ digits

let rec js_normalize_json = function
  | Json.Number text -> (
      match float_of_string_opt text with
      | Some value when Float.is_finite value ->
          Json.Number (js_number_text value)
      | _ -> Json.Null)
  | Json.Array items -> Json.Array (List.map js_normalize_json items)
  | Json.Object fields ->
      Json.Object (List.map (fun (k, v) -> (k, js_normalize_json v)) fields)
  | value -> value

type sourced_diagnostic = { source : string; diagnostic : Config.diagnostic }

type loaded = {
  entries : entry list;
  config : Config.t;
  diagnostics : sourced_diagnostic list;
  references : string list;
}

let join = Platform.Paths.join

let read_file path =
  try
    let channel = open_in_bin path in
    let length = in_channel_length channel in
    let text = really_input_string channel length in
    close_in channel;
    Some text
  with Sys_error _ | End_of_file -> None

(* --- {env:VAR} / {file:path} substitution (config/variable.ts) --- *)

let replace_env getenv escape text =
  let buf = Buffer.create (String.length text) in
  let len = String.length text in
  let rec loop i =
    if i >= len then Buffer.contents buf
    else if i + 5 <= len && String.sub text i 5 = "{env:" then
      match String.index_from_opt text i '}' with
      | Some close when close > i + 5 ->
          let name = String.sub text (i + 5) (close - i - 5) in
          let value = Option.value (getenv name) ~default:"" in
          let value =
            if escape then
              let printed = Json.to_string (Json.String value) in
              String.sub printed 1 (String.length printed - 2)
            else value
          in
          Buffer.add_string buf value;
          loop (close + 1)
      | _ ->
          Buffer.add_char buf text.[i];
          loop (i + 1)
    else begin
      Buffer.add_char buf text.[i];
      loop (i + 1)
    end
  in
  loop 0

let contains_sub text needle =
  let len = String.length text and nlen = String.length needle in
  let rec go i =
    i + nlen <= len && (String.sub text i nlen = needle || go (i + 1))
  in
  go 0

let trim text =
  let len = String.length text in
  let is_space = function ' ' | '\t' | '\n' | '\r' | '\012' | '\011' -> true | _ -> false in
  let first = ref 0 and last = ref (len - 1) in
  while !first < len && is_space text.[!first] do
    incr first
  done;
  while !last >= !first && is_space text.[!last] do
    decr last
  done;
  if !last < !first then "" else String.sub text !first (!last - !first + 1)

let substitute_files ~home ~dir text =
  let buf = Buffer.create (String.length text) in
  let references = ref [] in
  let len = String.length text in
  let rec loop i =
    if i >= len then (Buffer.contents buf, List.rev !references)
    else if i + 6 <= len && String.sub text i 6 = "{file:" then
      match String.index_from_opt text i '}' with
      | Some close when close > i + 6 ->
          let token = String.sub text i (close - i + 1) in
          let line_start =
            match
              if i = 0 then None
              else String.rindex_from_opt text (i - 1) '\n'
            with
            | Some index -> index + 1
            | None -> 0
          in
          let prefix = trim (String.sub text line_start (i - line_start)) in
          if String.length prefix >= 2 && String.sub prefix 0 2 = "//" then begin
            Buffer.add_string buf token;
            loop (close + 1)
          end
          else begin
            let file_path = String.sub text (i + 6) (close - i - 6) in
            let expanded =
              if String.length file_path >= 2 && String.sub file_path 0 2 = "~/"
              then join home (String.sub file_path 2 (String.length file_path - 2))
              else file_path
            in
            let resolved =
              if String.length expanded > 0 && expanded.[0] = '/' then
                Config_discovery.normalize expanded
              else Config_discovery.normalize (join dir expanded)
            in
            references := resolved :: !references;
            (* A missing or unreadable file substitutes empty, like a
               missing {env:VAR}. *)
            let content = Option.value (read_file resolved) ~default:"" in
            let printed = Json.to_string (Json.String (trim content)) in
            Buffer.add_string buf
              (String.sub printed 1 (String.length printed - 2));
            loop (close + 1)
          end
      | _ ->
          Buffer.add_char buf text.[i];
          loop (i + 1)
    else begin
      Buffer.add_char buf text.[i];
      loop (i + 1)
    end
  in
  loop 0

let substitute ?(getenv = Sys.getenv_opt) ~home ~dir text =
  if not (contains_sub text "{file:") then
    (Config.substitute_env ~getenv text, [])
  else
    let raw, references =
      substitute_files ~home ~dir (replace_env getenv false text)
    in
    if not (contains_sub text "{env:") then (raw, references)
    else
      match Json.parse raw with
      | Ok _ -> (raw, references)
      | Error _ ->
          substitute_files ~home ~dir (replace_env getenv true text)

(* --- legacy normalization (config/normalize.ts) --- *)

let normalize_action = function
  | "write" | "patch" | "apply_patch" -> "edit"
  | "task" -> "subagent"
  | "bash" -> "shell"
  | "experimental_image_generate" -> "generate_image"
  | "experimental_video_generate" -> "generate_video"
  | action -> action

let renamed_tool = function
  | "experimental_image_generate" -> "generate_image"
  | "experimental_video_generate" -> "generate_video"
  | action -> action

let provider_id = function
  | "azure-cognitive-services" -> "azure"
  | "google-vertex-anthropic" -> "google-vertex"
  | id -> id

(* Lite: legacy (v1) config normalization/migration is not
   included, consistent with the v1 data migration cut. Current
   Config.Info fields pass through; unknown/legacy keys are
   stripped. Run the full build once to migrate old config. *)
let normalize_legacy value =
  match value with
  | Json.Object fields ->
      let info_fields =
        [
          "$schema"; "shell"; "model"; "default_agent"; "update"; "share";
          "enterprise"; "username"; "timezone"; "automations"; "permissions";
          "policies"; "agents"; "snapshots"; "watcher"; "formatter"; "lsp";
          "media"; "tool_output"; "mcp"; "compaction"; "skills"; "commands";
          "instructions"; "references"; "websearch"; "plugins"; "worktree";
          "warming"; "providers"; "identities"; "experimental";
        ]
      in
      let fields =
        (* Minimal legacy provider map: provider -> providers,
           npm -> package, options -> settings. Full legacy
           normalization remains not included. *)
        match List.assoc_opt "provider" fields with
        | Some (Json.Object providers)
          when List.assoc_opt "providers" fields = None ->
            let convert = function
              | Json.Object entry ->
                  Json.Object
                    (List.filter_map
                       (fun (key, value) ->
                         match key with
                         | "npm" -> Some ("package", value)
                         | "options" -> Some ("settings", value)
                         | "name" | "models" | "env" -> Some (key, value)
                         | _ -> None)
                       entry)
              | other -> other
            in
            ("providers",
             Json.Object
               (List.map (fun (id, entry) -> (id, convert entry)) providers))
            :: List.remove_assoc "provider" fields
        | _ -> fields
      in
      ( Json.Object
          (List.filter (fun (key, _) -> List.mem key info_fields) fields),
        [] )
  | _ ->
      ( Json.Object [],
        [
          {
            Config.kind = Invalid;
            path = [ "$" ];
            message =
              "rejected configuration because its root is not an object";
          };
        ] )

(* --- document parsing (parseInfo) --- *)

let parse_document ?getenv ~home ~dir ~source text =
  let substituted, references = substitute ?getenv ~home ~dir text in
  match Json.parse substituted with
  | Error _ ->
      ( None,
        [
          {
            source;
            diagnostic =
              {
                Config.kind = Config.Invalid;
                path = [ "$" ];
                message = "rejected malformed JSON or JSONC document";
              };
          };
        ],
        references )
  | Ok value -> (
      let normalized, legacy_diagnostics = normalize_legacy value in
      (* A non-object root is rejected outright: no document
         entry at all (parseInfo returns undefined). *)
      match value with
      | Json.Object _ -> (
          match Config.decode normalized with
          | Ok (info, found) ->
              ( Some info,
                List.map
                  (fun diagnostic -> { source; diagnostic })
                  (legacy_diagnostics @ found),
                references )
          | Error found ->
              ( None,
                List.map
                  (fun diagnostic -> { source; diagnostic })
                  (legacy_diagnostics @ found),
                references ))
      | _ ->
          ( None,
            List.map
              (fun diagnostic -> { source; diagnostic })
              legacy_diagnostics,
            references ))

(* fs.readFileStringSafe: NotFound/AccessDenied yield undefined,
   every other error (EISDIR when OPENCODE_CONFIG points at a
   directory) propagates and fails the load. *)
let read_file_safe path =
  try
    let fd = Unix.openfile path [ Unix.O_RDONLY ] 0 in
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 8192 in
    let rec go () =
      match Unix.read fd chunk 0 (Bytes.length chunk) with
      | 0 -> ()
      | n -> Buffer.add_subbytes buf chunk 0 n; go ()
    in
    go ();
    Unix.close fd;
    Some (Buffer.contents buf)
  with
  | Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR | Unix.EACCES | Unix.EPERM), _, _) -> None
  | Unix.Unix_error (error, _, _) ->
      raise
        (Sys_error
           (Printf.sprintf "%s: %s" path (Unix.error_message error)))

let load_file ?getenv ~home path =
  match read_file_safe path with
  | None -> (None, [], [])
  | Some text ->
      let info, diagnostics, references =
        parse_document ?getenv ~home ~dir:(Filename.dirname path) ~source:path
          text
      in
      let entry =
        Option.map (fun info -> Document { path = Some path; info }) info
      in
      (entry, diagnostics, path :: references)

(* loadDirectory: opencode.json then opencode.jsonc, then the
   directory entry itself, even when the directory is absent. *)
let load_directory ?getenv ~home directory =
  let entries, diagnostics, references =
    List.fold_left
      (fun (entries, diagnostics, references) name ->
        let entry, found, refs =
          load_file ?getenv ~home (join directory name)
        in
        ( entries @ Option.to_list entry,
          diagnostics @ found,
          references @ refs ))
      ([], [], []) Config_discovery.names
  in
  (entries @ [ Directory directory ], diagnostics, references)

(* FlagResolve for project_overlay only (flag/resolve.ts): env
   OPENCODE_FLAGS override, then the last experimental document,
   then all/all_flags, then the channel default (on in local/dev,
   off in releases). Channel is the embedded latest here. *)
let project_overlay_enabled ?getenv entries =
  let getenv = Option.value getenv ~default:Sys.getenv_opt in
  let overrides = Option.value (getenv "OPENCODE_FLAGS") ~default:"" in
  let env =
    String.split_on_char ',' overrides
    |> List.map String.trim
    |> List.filter (fun item -> item <> "")
    |> List.map (fun item ->
           if item.[0] = '-' then
             (String.sub item 1 (String.length item - 1), false)
           else (item, true))
    |> List.rev
  in
  let experimental_of = function
    | Document { info; _ } -> List.assoc_opt "experimental" info.Config.extra
    | Integration { info; _ } ->
        List.assoc_opt "experimental" info.Config.extra
    | Wellknown { info; _ } ->
        List.assoc_opt "experimental" info.Config.extra
    | Directory _ -> None
  in
  let last_experimental =
    List.fold_left
      (fun acc entry ->
        match experimental_of entry with
        | Some _ as value -> value
        | None -> acc)
      None entries
  in
  let all_flags =
    List.fold_left
      (fun acc entry ->
        match experimental_of entry with
        | Some experimental -> (
            match Json.find "all_flags" experimental with
            | Some (Json.Bool flag) -> flag
            | _ -> acc)
        | None -> acc)
      false entries
  in
  let override =
    match List.assoc_opt "project_overlay" env with
    | Some _ as value -> value
    | None -> if List.assoc_opt "all" env = Some true then Some true else None
  in
  match override with
  | Some enabled -> enabled
  | None -> (
      let configured =
        match last_experimental with
        | Some experimental -> (
            match Json.find "project_overlay" experimental with
            | Some (Json.Bool flag) -> Some flag
            | _ -> None)
        | None -> None
      in
      match configured with
      | Some enabled -> enabled
      | None -> all_flags)

let load ?getenv ?content ~(paths : Platform.Paths.t)
    ~(sources : Config_discovery.sources) ~start () =
  let home = paths.home in
  let diagnostics = ref [] in
  let references = ref [] in
  let collect (entries, found, refs) =
    diagnostics := !diagnostics @ found;
    references := !references @ refs;
    entries
  in
  let managed =
    match sources.system with
    | Some (directory, true) -> collect (load_directory ?getenv ~home directory)
    | _ -> []
  in
  let managed_policies =
    managed
    |> List.filter_map (function
         | Document { path; info } -> (
             match info.Config.policies with
             | Some _ ->
                 Some
                   (Document
                      {
                        path;
                        info =
                          { Config.empty with Config.policies = info.policies };
                      })
             | None -> None)
         | Integration _ -> None
         | Wellknown _ -> None
         | Directory _ -> None)
    |> List.rev
  in
  let managed_settings =
    List.map
      (function
        | Document { path; info } ->
            Document
              { path; info = { info with Config.policies = None } }
        | Integration _ as entry -> entry
        | Wellknown _ as entry -> entry
        | Directory _ as entry -> entry)
      managed
  in
  let global_entries =
    match sources.global with
    | Some directory -> collect (load_directory ?getenv ~home directory)
    | None -> []
  in
  let explicit =
    match sources.explicit with
    | Some path ->
        collect
          (let entry, found, refs = load_file ?getenv ~home path in
           (Option.to_list entry, found, refs))
    | None -> []
  in
  let direct =
    List.concat_map
      (fun path ->
        collect
          (let entry, found, refs = load_file ?getenv ~home path in
           (Option.to_list entry, found, refs)))
      sources.direct
  in
  let project =
    sources.project
    |> List.filter (fun (_, present) -> present)
    |> List.concat_map (fun (directory, _) ->
           collect (load_directory ?getenv ~home directory))
  in
  let content_entries =
    match content with
    | None -> []
    | Some text ->
        let info, found, refs =
          parse_document ?getenv ~home ~dir:start
            ~source:"OPENCODE_CONFIG_CONTENT" text
        in
        diagnostics := !diagnostics @ found;
        references := !references @ refs;
        Option.to_list
          (Option.map (fun info -> Document { path = None; info }) info)
  in
  (* Project overlay: <global config>/project/<project-id>, read
     like an extra .opencode directory ranking above the repo's
     own, below inline content and managed settings. Resolved
     from everything but the overlay itself; a missing overlay
     directory still contributes its Directory entry so later
     creation is picked up on reload. *)
  let overlay_entries =
    let below =
      managed_policies @ global_entries @ explicit @ direct @ project
    in
    if
      project_overlay_enabled ?getenv
        (below @ content_entries @ managed_settings)
    then
      let directory =
        join (join paths.config "project") (Project_id.resolve start)
      in
      collect (load_directory ?getenv ~home directory)
    else []
  in
  let entries =
    managed_policies @ global_entries @ explicit @ direct @ project
    @ overlay_entries @ content_entries @ managed_settings
  in
  let config =
    Config.merge
      (List.filter_map
         (function
           | Document { info; _ } -> Some info
           | Integration { info; _ } -> Some info
           | Wellknown { info; _ } -> Some info
           | Directory _ -> None)
         entries)
  in
  {
    entries;
    config;
    diagnostics = !diagnostics;
    references = Config_discovery.dedup !references;
  }

(* --- Remote integration documents (config/integration.ts) --- *)

(* ConfigPolicy.Action / Effect literals. *)
let policy_actions =
  [
    "provider.use";
    "tool.use";
    "experimental.tool.auto";
    "experimental.permission.save";
    "experimental.server.pair";
    "integration.connect";
    "integration.use";
    "mcp.use";
    "skill.use";
    "plugin.use";
    "websearch.use";
  ]

(* ConfigIntegration.Remote + make: the allow-listed keys of a
   remote config (Console), sanitized before it enters config
   entries. Only providers, the default model/agent, agents,
   compaction, tool output and media limits, session warming,
   remote MCP servers, policies and the web search selection are
   read; keys which run programs or loosen permissions on this
   machine (plugins, commands, shell, permissions, ...) stay out,
   and a newer remote source's other keys can never reject the
   document. Providers/mcp/websearch/policies are strict: a
   malformed value rejects the whole document (None). The lenient
   keys drop only themselves, an unparseable agent drops only
   that agent, and a policy statement whose action/effect this
   version does not know is dropped so a newer source can extend
   either enum (malformed statements still reject). *)
let sanitize_remote (remote : Json.t) : Json.t option =
  let fields_of = function Json.Object fields -> Some fields | _ -> None in
  let without_credentials = function
    | Json.Object fields ->
        Json.Object
          (List.filter
             (fun (key, _) ->
               not (List.mem key [ "apiKey"; "authToken"; "accessToken" ]))
             fields)
    | other -> other
  in
  (* The connection supplies credentials; [env] would read local
     variables as this provider's key, and settings must not carry
     credential keys at provider, model or variant level. *)
  let sanitize_settings fields =
    List.map
      (fun (key, value) ->
        if key = "settings" then (key, without_credentials value)
        else (key, value))
      fields
  in
  let sanitize_model = function
    | Json.Object fields ->
        let fields = sanitize_settings fields in
        let fields =
          List.map
            (fun (key, value) ->
              match (key, value) with
              | "variants", Json.Array variants ->
                  ( key,
                    Json.Array
                      (List.map
                         (function
                           | Json.Object variant ->
                               Json.Object (sanitize_settings variant)
                           | other -> other)
                         variants) )
              | _ -> (key, value))
            fields
        in
        Some (Json.Object fields)
    | _ -> None
  in
  let sanitize_provider = function
    | Json.Object fields ->
        let fields =
          List.filter (fun (key, _) -> key <> "env") fields
          |> sanitize_settings
        in
        let models =
          match List.assoc_opt "models" fields with
          | None -> Some fields
          | Some (Json.Object models) ->
              let rec go acc = function
                | [] -> Some (List.rev acc)
                | (id, model) :: rest -> (
                    match sanitize_model model with
                    | Some model -> go ((id, model) :: acc) rest
                    | None -> None)
              in
              Option.map
                (fun models ->
                  List.map
                    (fun (key, value) ->
                      if key = "models" then (key, Json.Object models)
                      else (key, value))
                    fields)
                (go [] models)
          | Some _ -> None
        in
        Option.map (fun fields -> Json.Object fields) models
    | _ -> None
  in
  (* ConfigModel.Selection: "provider/model[#variant]" or
     {providerID, model, variant?}. Returns the provider ID. *)
  let model_provider = function
    | Json.String text -> (
        match String.index_opt text '/' with
        | Some slash when slash > 0 && slash < String.length text - 1 ->
            let provider = String.sub text 0 slash in
            if String.contains provider '#' then None else Some provider
        | _ -> None)
    | Json.Object fields -> (
        match
          ( Option.bind (List.assoc_opt "providerID" fields) Json.as_string,
            Option.bind (List.assoc_opt "model" fields) Json.as_string )
        with
        | Some provider, Some model
          when provider <> "" && model <> ""
               && (not (String.contains provider '/'))
               && (not (String.contains provider '#'))
               && not (String.contains model '#') -> (
            match List.assoc_opt "variant" fields with
            | None -> Some provider
            | Some (Json.String variant)
              when variant <> "" && not (String.contains variant '#') ->
                Some provider
            | Some _ -> None)
        | _ -> None)
    | _ -> None
  in
  match fields_of remote with
  | None -> None
  | Some fields -> (
      let get key = List.assoc_opt key fields in
      (* Strict: providers. *)
      let providers =
        match get "providers" with
        | None -> Some None
        | Some (Json.Object providers) ->
            let rec go acc = function
              | [] -> Some (Some (List.rev acc))
              | (id, provider) :: rest -> (
                  match sanitize_provider provider with
                  | Some provider -> go ((id, provider) :: acc) rest
                  | None -> None)
            in
            go [] providers
        | Some _ -> None
      in
      (* Strict: mcp, remote servers only (local servers would run
         a command on this machine); the timeout does not carry. *)
      let mcp =
        match get "mcp" with
        | None -> Some None
        | Some (Json.Object mcp_fields) -> (
            match List.assoc_opt "servers" mcp_fields with
            | None -> Some None
            | Some (Json.Object servers) ->
                let rec go acc = function
                  | [] -> Some (Some (List.rev acc))
                  | (name, (Json.Object server as value)) :: rest -> (
                      match
                        Option.bind (List.assoc_opt "type" server)
                          Json.as_string
                      with
                      | Some "remote" ->
                          if
                            Option.bind (List.assoc_opt "url" server)
                              Json.as_string
                            = None
                          then None
                          else go ((name, value) :: acc) rest
                      | Some "local" -> go acc rest
                      | _ -> None)
                  | _ :: _ -> None
                in
                Option.map
                  (Option.map (fun servers ->
                       Json.Object [ ("servers", Json.Object servers) ]))
                  (go [] servers)
            | Some _ -> None)
        | Some _ -> None
      in
      (* Strict: websearch selection (false or {provider}). *)
      let websearch =
        match get "websearch" with
        | None -> Some None
        | Some (Json.Bool false as value) -> Some (Some value)
        | Some (Json.Object selection as value) ->
            if
              Option.bind (List.assoc_opt "provider" selection)
                Json.as_string
              <> None
            then Some (Some value)
            else None
        | Some _ -> None
      in
      (* Policies: unknown action/effect statements drop; a
         malformed remaining statement rejects the document. *)
      let policies =
        match get "policies" with
        | None -> Some None
        | Some (Json.Array statements) ->
            let known key allowed statement =
              match Json.find key statement with
              | Some (Json.String value) -> List.mem value allowed
              | _ -> true
            in
            let kept =
              List.filter
                (fun statement ->
                  known "action" policy_actions statement
                  && known "effect" [ "allow"; "deny" ] statement)
                statements
            in
            if
              List.for_all
                (fun statement ->
                  match
                    ( Option.bind (Json.find "action" statement)
                        Json.as_string,
                      Option.bind (Json.find "resource" statement)
                        Json.as_string,
                      Option.bind (Json.find "effect" statement)
                        Json.as_string )
                  with
                  | Some action, Some _, Some effect ->
                      List.mem action policy_actions
                      && (effect = "allow" || effect = "deny")
                  | _ -> false)
                kept
            then Some (Some kept)
            else None
        | Some _ -> None
      in
      match (providers, mcp, websearch, policies) with
      | Some providers, Some mcp, Some websearch, Some policies ->
          let provider_ids =
            Option.value providers ~default:[] |> List.map fst
          in
          (* Only a model of the document's own providers, so it
             can't pick one of the person's own providers. *)
          let own_model value =
            match model_provider value with
            | Some provider when List.mem provider provider_ids -> Some value
            | _ -> None
          in
          (* RemoteAgent: [request] is left out (its headers/body
             would ride on calls made with the person's own keys);
             [allow] permission rules would loosen permissions. *)
          let sanitize_agent = function
            | Json.Object agent ->
                let keep key valid =
                  match List.assoc_opt key agent with
                  | Some value when valid value -> [ (key, value) ]
                  | _ -> []
                in
                let is_string = function Json.String _ -> true | _ -> false in
                let is_bool = function Json.Bool _ -> true | _ -> false in
                let model =
                  match List.assoc_opt "model" agent with
                  | Some value -> (
                      match own_model value with
                      | Some value -> [ ("model", value) ]
                      | None -> [])
                  | None -> []
                in
                let permissions =
                  match List.assoc_opt "permissions" agent with
                  | Some (Json.Array rules) ->
                      let rules =
                        List.filter
                          (fun rule ->
                            match
                              ( Option.bind (Json.find "action" rule)
                                  Json.as_string,
                                Option.bind (Json.find "resource" rule)
                                  Json.as_string,
                                Option.bind (Json.find "effect" rule)
                                  Json.as_string )
                            with
                            | Some _, Some _, Some effect ->
                                List.mem effect [ "deny"; "ask" ]
                            | _ -> false)
                          rules
                      in
                      if rules = [] then []
                      else [ ("permissions", Json.Array rules) ]
                  | _ -> []
                in
                Some
                  (Json.Object
                     (model
                     @ keep "system" is_string
                     @ keep "description" is_string
                     @ keep "mode" (function
                         | Json.String mode ->
                             List.mem mode [ "subagent"; "primary"; "all" ]
                         | _ -> false)
                     @ keep "hidden" is_bool
                     @ keep "color" (function
                         | Json.String color ->
                             String.length color = 7 && color.[0] = '#'
                         | _ -> false)
                     @ keep "steps" (fun value ->
                           match Json.as_int value with
                           | Some steps -> steps > 0
                           | None -> false)
                     @ keep "disabled" is_bool @ permissions))
            | _ -> None
          in
          let agents =
            match get "agents" with
            | Some (Json.Object agents) ->
                Some
                  (Json.Object
                     (List.filter_map
                        (fun (id, agent) ->
                          Option.map
                            (fun agent -> (id, agent))
                            (sanitize_agent agent))
                        agents))
            | _ -> None
          in
          let lenient_object key =
            match get key with
            | Some (Json.Object _ as value) -> [ (key, value) ]
            | _ -> []
          in
          let warming =
            match get "warming" with
            | Some (Json.Bool _ as value) -> [ ("warming", value) ]
            | _ -> lenient_object "warming"
          in
          Some
            (Json.Object
               ((match providers with
                 | Some providers -> [ ("providers", Json.Object providers) ]
                 | None -> [])
               @ (match get "model" with
                  | Some value -> (
                      match own_model value with
                      | Some value -> [ ("model", value) ]
                      | None -> [])
                  | None -> [])
               @ (match get "default_agent" with
                  | Some (Json.String _ as value) ->
                      [ ("default_agent", value) ]
                  | _ -> [])
               @ lenient_object "compaction"
               @ lenient_object "tool_output" @ lenient_object "media"
               @ warming
               @ (match agents with
                  | Some agents -> [ ("agents", agents) ]
                  | None -> [])
               @ (match mcp with
                  | Some mcp -> [ ("mcp", mcp) ]
                  | None -> [])
               @ (match policies with
                  | Some policies -> [ ("policies", Json.Array policies) ]
                  | None -> [])
               @
               match websearch with
               | Some websearch -> [ ("websearch", websearch) ]
               | None -> []))
      | _ -> None)

(* A sanitized remote document decoded as config; None when the
   remote document is malformed in a strict key. No {env:}/{file:}
   substitution: the document arrives as JSON, not as a file. *)
let remote_document remote =
  match sanitize_remote remote with
  | None -> None
  | Some sanitized -> (
      match Config.decode sanitized with
      | Ok (info, _) -> Some info
      | Error _ -> None)

(* ConfigIntegration.result withheld form: only the policies
   survive, so denying an integration never lifts the restrictions
   its document carries. *)
let withhold entry =
  let policies_only info =
    { Config.empty with Config.policies = info.Config.policies }
  in
  match entry with
  | Integration ({ info; _ } as document) ->
      Integration { document with info = policies_only info }
  | Wellknown ({ info; _ } as document) ->
      Wellknown { document with info = policies_only info }
  | entry -> entry

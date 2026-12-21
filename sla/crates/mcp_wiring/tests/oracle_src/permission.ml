(* Oracle face for Permission: verbatim rule engine from
   lib/permission.ml, restricted to the Rules policy shape
   (override/fallback are Rules concatenations, which agree with
   the real shapes on every input decide can build: saved rules
   only Allow, unattended rules only override). Request ids are a
   deterministic counter. *)

type effect = Allow | Deny | Ask

let effect_to_string = function Allow -> "allow" | Deny -> "deny" | Ask -> "ask"

let effect_of_string = function
  | "allow" -> Some Allow
  | "deny" -> Some Deny
  | "ask" -> Some Ask
  | _ -> None

type rule = { action : string; resource : string; effect : effect }
type ruleset = rule list

type reply = Once | Always | Reject

let reply_to_string = function
  | Once -> "once"
  | Always -> "always"
  | Reject -> "reject"

let id_counter = ref 0

let create_id () =
  id_counter := !id_counter + 1;
  "per_" ^ string_of_int !id_counter

let script_reset_id_counter () = id_counter := 0

type source = { message_id : string; id : string }

type request = {
  id : string;
  session_id : string;
  action : string;
  resources : string list;
  save : string list option;
  source : source option;
  message : string option;
  required : bool;
  (* Permission.assert metadata (artifact_publish carries title,
     provider, destination, visibility for the prompt). *)
  metadata : (string * string) list;
  (* Native-typed metadata (glob/grep assert booleans/numbers,
     generate_image/video carry {...input, model}); when present
     it replaces [metadata] on the wire. *)
  metadata_json : (string * Message.json) list option;
  (* The invoking tool call (acp/permission.ts Input.tool): ACP
     permission previews/title/locations/rawInput derive from it.
     None for asks raised outside a tool call. *)
  tool_name : string option;
  tool_input : Message.json option;
  (* Project scope the ask was raised in (location.project.id in
     the original, where the Permission service and its pending
     set are per-location). Internal only, never on the wire.
     [None] = unscoped legacy/internal ask: an Always reply may
     settle other pending asks only within the same session or
     the same scope, never across projects. *)
  scope : string option;
  (* Permission.assert metadata.files: the edit/write/patch diff
     preview (FileDiff.Info array) shown with the approval;
     acp/permission.ts permissionPreviews applies it to disk. *)
  files : Message.json option;
}

let make_request ?id ?save ?source ?message ?scope ?(required = false)
    ?(metadata = []) ?metadata_json ?tool_name ?tool_input ?files ~session_id ~action
    ~resources
    () =
  {
    id = Option.value id ~default:(create_id ());
    session_id;
    action;
    resources;
    save;
    source;
    message;
    required;
    metadata;
    metadata_json;
    tool_name;
    tool_input;
    scope;
    files;
  }

let normalize_slashes s = String.map (fun c -> if c = '\\' then '/' else c) s

(* Tokens after the original's regex compilation: '*' -> any run,
   '?' -> any single char, everything else literal. A trailing " *"
   becomes an optional group: "foo *" matches "foo" and "foo ...".
   The original compiles to a JS RegExp without the u flag, so '.'
   is one UTF-16 code unit: a BMP character is one unit, an astral
   character two. Decode UTF-8 into code units to match. Matching
   is the classic two-row DP, O(tokens * units), no backtracking
   blowup on patterns like "*a*a*a*b". *)
type token = Lit of int | Star | Quest

let code_units s =
  let len = String.length s in
  let units = ref [] in
  let push cp =
    if cp < 0x10000 then units := cp :: !units
    else begin
      let v = cp - 0x10000 in
      units := (0xDC00 + (v land 0x3FF)) :: (0xD800 + (v lsr 10)) :: !units
    end
  in
  let cont i =
    if i < len then
      let c = Char.code s.[i] in
      if c >= 0x80 && c < 0xC0 then Some (c land 0x3F) else None
    else None
  in
  let rec go i =
    if i < len then begin
      let c = Char.code s.[i] in
      if c < 0x80 then begin push c; go (i + 1) end
      else if c >= 0xC2 && c < 0xE0 then
        match cont (i + 1) with
        | Some a -> push (((c land 0x1F) lsl 6) lor a); go (i + 2)
        | None -> push (0x110000 + c); go (i + 1)
      else if c >= 0xE0 && c < 0xF0 then
        match (cont (i + 1), cont (i + 2)) with
        | Some a, Some b ->
            push (((c land 0x0F) lsl 12) lor (a lsl 6) lor b); go (i + 3)
        | _ -> push (0x110000 + c); go (i + 1)
      else if c >= 0xF0 && c < 0xF5 then
        match (cont (i + 1), cont (i + 2), cont (i + 3)) with
        | Some a, Some b, Some d ->
            push
              (((c land 0x07) lsl 18) lor (a lsl 12) lor (b lsl 6) lor d);
            go (i + 4)
        | _ -> push (0x110000 + c); go (i + 1)
      else begin push (0x110000 + c); go (i + 1) end
    end
  in
  go 0;
  Array.of_list (List.rev !units)

(* JS RegExp i flag: Unicode simple case folding. Cover ASCII,
   Latin-1, Greek and Cyrillic capitals; other units fold to
   themselves. *)
let fold_unit u =
  if u >= 0x41 && u <= 0x5A then u + 0x20
  else if u >= 0xC0 && u <= 0xDE && u <> 0xD7 then u + 0x20
  else if u >= 0x391 && u <= 0x3A1 then u + 0x20
  else if u >= 0x3A3 && u <= 0x3AB then u + 0x20
  else if u >= 0x410 && u <= 0x42F then u + 0x20
  else if u = 0x212A then Char.code 'k'
  else if u = 0x178 then 0xFF
  else if u = 0x17F then Char.code 's'
  else u

let tokens_of_pattern pattern =
  Array.map
    (fun u ->
      if u = Char.code '*' then Star
      else if u = Char.code '?' then Quest
      else Lit u)
    (code_units pattern)

let match_tokens ~ignore_case tokens input =
  let n = Array.length input in
  let prev = Array.make (n + 1) false in
  prev.(0) <- true;
  Array.iter
    (fun token ->
      let cur = Array.make (n + 1) false in
      (match token with
       | Star ->
           cur.(0) <- prev.(0);
           for j = 1 to n do
             cur.(j) <- prev.(j) || cur.(j - 1)
           done
       | Quest ->
           for j = 1 to n do
             cur.(j) <- prev.(j - 1)
           done
       | Lit c ->
           let c = if ignore_case then fold_unit c else c in
           for j = 1 to n do
             let d = input.(j - 1) in
             let d = if ignore_case then fold_unit d else d in
             cur.(j) <- prev.(j - 1) && c = d
           done);
      Array.blit cur 0 prev 0 (n + 1))
    tokens;
  prev.(n)

let wildcard_match ?(ignore_case = false) input pattern =
  let input = code_units (normalize_slashes input) in
  let pattern = normalize_slashes pattern in
  let len = String.length pattern in
  if len >= 2 && pattern.[len - 2] = ' ' && pattern.[len - 1] = '*' then
    (* escaped.endsWith(" .*") -> "( .*)?" *)
    let prefix = String.sub pattern 0 (len - 2) in
    match_tokens ~ignore_case (tokens_of_pattern prefix) input
    || match_tokens ~ignore_case
         (Array.append (tokens_of_pattern prefix) [| Lit (Char.code ' '); Star |])
         input
  else match_tokens ~ignore_case (tokens_of_pattern pattern) input

let path_actions = [ "external_directory"; "read"; "edit" ]
let explicit_actions = [ "artifact_publish" ]

let is_universal_pattern pattern =
  let len = String.length pattern in
  let stars_end =
    let rec go i = if i < len && pattern.[i] = '*' then go (i + 1) else i in
    go 0
  in
  stars_end > 0
  && (stars_end = len
     || (stars_end + 2 = len && pattern.[stars_end] = ' '
        && pattern.[stars_end + 1] = '*'))

let is_windows_rest s =
  let len = String.length s in
  (len >= 3
  && ((s.[0] >= 'A' && s.[0] <= 'Z') || (s.[0] >= 'a' && s.[0] <= 'z'))
  && s.[1] = ':' && (s.[2] = '/' || s.[2] = '\\'))
  || (len >= 2 && s.[0] = '/' && s.[1] = '/')
  || (len >= 2 && s.[0] = '\\' && s.[1] = '\\')

let is_workspace_id s =
  String.length s > 4 && String.sub s 0 4 = "wrk_"
  && String.for_all
       (fun c ->
         (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
         || (c >= '0' && c <= '9') || c = '_' || c = '-')
       (String.sub s 4 (String.length s - 4))

type evaluate_options = {
  case_insensitive : bool option;
  machine_case_insensitive : (string -> bool option) option;
}

let default_options =
  { case_insensitive = None; machine_case_insensitive = None }

(* Machine.Name: ^[a-z][a-z0-9-]{1,62}$ and not "local". *)
let is_machine_name s =
  let len = String.length s in
  len >= 2 && len <= 63 && s <> "local" && s.[0] >= 'a' && s.[0] <= 'z'
  && String.for_all
       (fun c ->
         (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '-')
       s

(* MACHINE_REST: ^(?:/(?!/)|~|[A-Za-z]:[\\/]|\\|\*$) *)
let is_machine_rest s =
  s = "*"
  || (String.length s >= 1 && s.[0] = '~')
  || (String.length s >= 1 && s.[0] = '\\')
  || (String.length s >= 1 && s.[0] = '/'
      && (String.length s = 1 || s.[1] <> '/'))
  || (String.length s >= 3
      && ((s.[0] >= 'A' && s.[0] <= 'Z') || (s.[0] >= 'a' && s.[0] <= 'z'))
      && s.[1] = ':' && (s.[2] = '/' || s.[2] = '\\'))

(* policy.ts: path actions ignore case by default on darwin and
   win32; only Windows-shaped path resources ignore case on Linux,
   plus an explicit case_insensitive option. *)
let platform_ignores_case =
  lazy
    (Sys.os_type = "Win32" || Sys.os_type = "Cygwin"
     || Sys.file_exists "/System/Library/CoreServices")

let ignores_case ?(options = default_options) action resource =
  if not (List.mem action path_actions) then
    Sys.os_type = "Win32" || Sys.os_type = "Cygwin"
  else
    match resource with
    | Some resource when is_windows_rest resource -> true
    | Some resource -> (
        match String.index_opt resource ':' with
        | Some colon when colon > 1 ->
            let prefix = String.sub resource 0 colon in
            let rest =
              String.sub resource (colon + 1)
                (String.length resource - colon - 1)
            in
            if
              (prefix = "local" || is_machine_name prefix
              || is_workspace_id prefix)
              && is_windows_rest rest
            then true
            else if is_workspace_id prefix then false
            else if is_machine_name prefix && is_machine_rest rest then
              match
                Option.bind options.machine_case_insensitive (fun f ->
                    f prefix)
              with
              | Some value -> value
              | None ->
                  Option.value options.case_insensitive
                    ~default:(Lazy.force platform_ignores_case)
            else
              Option.value options.case_insensitive
                ~default:(Lazy.force platform_ignores_case)
        | _ ->
            Option.value options.case_insensitive
              ~default:(Lazy.force platform_ignores_case))
    | None ->
        Option.value options.case_insensitive ~default:(Lazy.force platform_ignores_case)

type policy = Rules of ruleset

let empty = Rules []
let from_rules rulesets = Rules (List.concat rulesets)

let is_empty = function Rules [] -> true | Rules _ -> false

let override base rulesets =
  let next = List.concat rulesets in
  if next = [] then base
  else match base with Rules rules -> Rules (rules @ next)

let fallback base secondary =
  if is_empty base then secondary
  else if is_empty secondary then base
  else match (base, secondary) with Rules a, Rules b -> Rules (a @ b)

let matches_action rule action =
  if
    rule.effect = Allow && rule.action <> action
    && List.mem action explicit_actions
  then false
  else
    wildcard_match
      ~ignore_case:(Sys.os_type = "Win32" || Sys.os_type = "Cygwin")
      action rule.action

let match_last ?(options = default_options) rules action resource =
  let ignore_case = ignores_case ~options action (Some resource) in
  List.fold_left
    (fun found rule ->
      if
        matches_action rule action
        && wildcard_match ~ignore_case resource rule.resource
      then Some rule
      else found)
    None rules

let evaluate_rule ?options policy action resource =
  match policy with Rules rules -> match_last ?options rules action resource

let evaluate ?options policy action resource =
  match evaluate_rule ?options policy action resource with
  | Some rule -> rule
  | None -> { action; resource = "*"; effect = Ask }

(* deny > ask > allow across resources *)
let evaluate_all ?options policy action resources =
  let effects =
    List.map (fun r -> (evaluate ?options policy action r).effect) resources
  in
  if List.mem Deny effects then Deny
  else if List.mem Ask effects then Ask
  else Allow

let fold_reachable initial rules action =
  List.fold_left
    (fun reachable rule ->
      if not (matches_action rule action) then reachable
      else if is_universal_pattern rule.resource then [ rule.effect ]
      else if List.mem rule.effect reachable then reachable
      else reachable @ [ rule.effect ])
    initial rules

let reachable_effects policy action =
  match policy with Rules rules -> fold_reachable [ Ask ] rules action

let is_action_denied policy action = reachable_effects policy action = [ Deny ]

let has_deny policy action = List.mem Deny (reachable_effects policy action)

let relevant policy action =
  match policy with
  | Rules rules -> List.filter (fun r -> matches_action r action) rules

let live_scoped initial rules action =
  List.fold_left
    (fun acc rule ->
      if not (matches_action rule action) then acc
      else if is_universal_pattern rule.resource then []
      else acc @ [ rule ])
    initial rules

let scoped_rules policy action =
  match policy with Rules rules -> live_scoped [] rules action

let saved_policy saved =
  from_rules
    [
      List.map
        (fun (action, resource) -> { action; resource; effect = Allow })
        saved;
    ]

type blocked = {
  rules : ruleset;
  permission : string;
  resources : string list;
  reason : string option;
}

let blocked_message blocked =
  Option.value blocked.reason
    ~default:("Permission denied: " ^ blocked.permission)

let permission_rejected_feedback =
  "This non-interactive run cannot ask the user for permission, so the \
   request was rejected. Continue without this action."

type managed_statement = {
  m_action : string;
  m_resource : string;
  m_effect : string; (* allow | deny *)
  m_message : string;
}

let policy_blocked_message organization =
  match organization with
  | Some name when name <> "" -> "Blocked by " ^ name ^ "'s policy"
  | Some _ -> "Blocked by your organization's policy"
  | None -> "Blocked by configuration policy"

let managed_match ?options ?tool_action ?tool_resource statements action
    resource =
  List.find_opt
    (fun statement ->
      statement.m_action = action
      && wildcard_match
           ~ignore_case:
             (ignores_case ?options
                (Option.value tool_action ~default:action)
                tool_resource)
           resource statement.m_resource)
    statements

let managed_decision statements action resource =
  match managed_match statements action resource with
  | Some statement -> statement.m_effect
  | None -> "allow"

type managed_tool_decision = Managed_deny of string | Managed_ask

let opaque_shell_denied statements action =
  let relevant =
    List.find_opt
      (fun statement ->
        statement.m_action = action
        &&
        if statement.m_effect = "allow" then
          statement.m_resource = "*" || statement.m_resource = "shell:*"
        else
          statement.m_resource = "*"
          || (String.length statement.m_resource >= 6
             && String.sub statement.m_resource 0 6 = "shell:"))
      statements
  in
  match relevant with
  | Some statement -> statement.m_effect = "deny"
  | None -> false

(* tool.use deny outranks experimental.tool.auto deny (fresh ask). *)
let managed_tool_policy ?options statements (request : request) =
  let denied =
    List.find_map
      (fun resource ->
        match
          managed_match ?options ~tool_action:request.action ~tool_resource:resource statements "tool.use"
            (request.action ^ ":" ^ resource)
        with
        | Some statement when statement.m_effect = "deny" ->
            Some statement.m_message
        | _ -> None)
      request.resources
  in
  match denied with
  | Some message -> Some (Managed_deny message)
  | None ->
    let auto_denied =
      List.exists
        (fun resource ->
          match
            managed_match ?options ~tool_action:request.action ~tool_resource:resource statements "experimental.tool.auto"
              (request.action ^ ":" ^ resource)
          with
          | Some statement -> statement.m_effect = "deny"
          | None -> false)
        request.resources
    in
    if auto_denied then Some Managed_ask
    else if
      request.action = "shell"
      && List.mem_assoc "reason" request.metadata
      && (opaque_shell_denied statements "tool.use"
         || opaque_shell_denied statements "experimental.tool.auto")
    then Some Managed_ask
    else None

let managed_save_denied ?options statements (request : request) =
  List.exists
    (fun resource ->
      match
        managed_match ?options ~tool_action:request.action ~tool_resource:resource statements "experimental.permission.save"
          (request.action ^ ":" ^ resource)
      with
      | Some statement -> statement.m_effect = "deny"
      | None -> false)
    (request.resources @ Option.value request.save ~default:[])

type decision =
  | Allowed
  | Denied of blocked
  | Asking of request

(* evaluateInput core: configured rules first (deny wins), saved
   approvals settle asks, unattended rules settle asks for work
   nobody is present to answer, otherwise ask. *)
let decide ?options ?unattended ?(managed = []) ~policy ~saved
    (request : request) =
  let base_effect =
    evaluate_all ?options policy request.action request.resources
  in
  if base_effect = Deny then
    Denied
      {
        rules = relevant policy request.action;
        permission = request.action;
        resources = request.resources;
        reason = request.message;
      }
  else
    match managed_tool_policy ?options managed request with
    | Some (Managed_deny message) ->
        Denied
          {
            rules = relevant policy request.action;
            permission = request.action;
            resources = request.resources;
            reason = Some message;
          }
    | Some Managed_ask -> (
        match unattended with
        | None -> Asking { request with required = true; save = None }
        | Some _ ->
            Denied
              {
                rules = relevant policy request.action;
                permission = request.action;
                resources = request.resources;
                reason =
                  Some
                    (Printf.sprintf
                       "Permission %s needs approval, and nobody is \
                        present to give it"
                       request.action);
              })
    | None ->
    let save_denied = managed_save_denied ?options managed request in
    let request = if save_denied then { request with save = None } else request in
    let effective =
      if save_denied then policy else fallback policy (saved_policy saved)
    in
    let effect =
      evaluate_all ?options effective request.action request.resources
    in
    match effect with
    | Allow -> Allowed
    | Deny ->
        Denied
          {
            rules = relevant effective request.action;
            permission = request.action;
            resources = request.resources;
            reason = request.message;
          }
    | Ask -> (
        match unattended with
        | None -> Asking request
        | Some rules ->
            let settled = override effective [ rules ] in
            if
              evaluate_all ?options settled request.action request.resources
              = Allow
            then Allowed
            else
              Denied
                {
                  rules = relevant effective request.action;
                  permission = request.action;
                  resources = request.resources;
                  reason =
                    Some
                      (Printf.sprintf
                         "Permission %s needs approval, and nobody is \
                          present to give it"
                         request.action);
                })


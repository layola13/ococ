(* UsageLimits (core/src/usage-limits.ts): the OpenCode Console
   workspace's Go allowance and member budgets for a location
   signed in to Console. Budgets come from the Console API, Go
   from the inference API sharing the Console origin; either
   refusing with 403 means nothing to show for that half, any
   other failure is Unavailable. The first read reporting Go asks
   the provider plugin to reload, at most once a minute per
   workspace. Connection resolution, HTTP, refresh requests and
   the clock are injected; the 15 second overall timeout belongs
   to the transport. *)

type meter = { percent : float; limited : bool; resets_at : int }

type go = { rolling : meter; weekly : meter; monthly : meter }

type budget_model = {
  provider_id : string;
  model_id : string;
  name : string;
  spent : float option;
}

type budget = {
  id : string;
  limit : float;
  spent : float;
  scope : string; (* "each" | "combined" *)
  per : string; (* "set" | "model" *)
  coverage : string; (* "all" | "models" *)
  models : budget_model list;
  vendors : string list;
  input_price_at_least : float option;
  picked : bool;
  shared : bool;
  resets_at : int;
}

type info = {
  workspace_id : string;
  workspace_name : string option;
  usage_url : string;
  go : go option;
  budgets : budget list;
}

type unavailable = { tag : string; message : string }

let unavailable message =
  { tag = "UsageLimits.UnavailableError"; message }

(* GET returning (status, body); Error is the transport failure. *)
type http = {
  get :
    url:string ->
    headers:(string * string) list ->
    (int * string, string) result;
}

type service = {
  (* The active OpenCode Console credential, if signed in. An
     Error is a resolution failure, reported as Unavailable. *)
  credential : unit -> (Credential.value option, string) result;
  http : http;
  refresh : string -> unit;
  now_ms : unit -> int;
  announced : (string, int) Hashtbl.t;
}

let make_service ~credential ~http ~refresh ~now_ms =
  { credential; http; refresh; now_ms; announced = Hashtbl.create 4 }

let metadata_of = function
  | Credential.Key { metadata; _ }
  | Credential.OAuth { metadata; _ }
  | Credential.External { metadata; _ } ->
      Option.value metadata ~default:[]

let access_of = function
  | Credential.Key { key; _ } -> key
  | Credential.OAuth { access; _ } -> access
  | Credential.External _ -> ""

let origin_of url =
  match String.index_opt url '/' with
  | None -> url
  | Some first -> (
      let rest = String.sub url (first + 1) (String.length url - first - 1) in
      if String.length rest > 0 && rest.[0] = '/' then
        let authority_start = first + 2 in
        match String.index_from_opt url authority_start '/' with
        | Some slash -> String.sub url 0 slash
        | None -> url
      else url)

let finite_field fields name =
  match List.assoc_opt name fields with
  | Some value -> (
      match Json.as_float value with
      | Some number when Float.is_finite number -> Some number
      | _ -> None)
  | None -> None

let string_field fields name =
  Option.bind (List.assoc_opt name fields) Json.as_string

let bool_field fields name =
  Option.bind (List.assoc_opt name fields) Json.as_bool

let date_field fields name =
  Option.bind (string_field fields name) Lite_stub.parse_iso8601_ms

let literal_field fields name allowed =
  match string_field fields name with
  | Some value when List.mem value allowed -> Some value
  | _ -> None

let budget_of_json = function
  | Json.Object fields ->
      let models =
        match List.assoc_opt "models" fields with
        | Some (Json.Array items) ->
            List.fold_right
              (fun item acc ->
                match (item, acc) with
                | Json.Object model, Some rest -> (
                    match
                      ( string_field model "providerID",
                        string_field model "modelID",
                        string_field model "name" )
                    with
                    | Some provider_id, Some model_id, Some name ->
                        Some
                          ({
                             provider_id;
                             model_id;
                             name;
                             spent = finite_field model "spentDollars";
                           }
                          :: rest)
                    | _ -> None)
                | _ -> None)
              items (Some [])
        | _ -> None
      in
      let vendors =
        match List.assoc_opt "vendors" fields with
        | Some (Json.Array items) ->
            List.fold_right
              (fun item acc ->
                match (item, acc) with
                | Json.Object vendor, Some rest -> (
                    match string_field vendor "name" with
                    | Some name -> Some (name :: rest)
                    | None -> None)
                | _ -> None)
              items (Some [])
        | _ -> None
      in
      (match
         ( string_field fields "ruleID",
           finite_field fields "limitDollars",
           finite_field fields "spentDollars",
           literal_field fields "scope" [ "each"; "combined" ],
           literal_field fields "per" [ "set"; "model" ],
           literal_field fields "coverage" [ "all"; "models" ],
           models,
           vendors,
           bool_field fields "picked",
           bool_field fields "shared",
           date_field fields "resetsAt" )
       with
      | ( Some id,
          Some limit,
          Some spent,
          Some scope,
          Some per,
          Some coverage,
          Some models,
          Some vendors,
          Some picked,
          Some shared,
          Some resets_at ) ->
          Some
            {
              id;
              limit;
              spent;
              scope;
              per;
              coverage;
              models;
              vendors;
              input_price_at_least = finite_field fields "inputPriceAtLeast";
              picked;
              shared;
              resets_at;
            }
      | _ -> None)
  | _ -> None

let meter_of_json = function
  | Json.Object fields -> (
      match
        ( literal_field fields "status" [ "ok"; "rate-limited" ],
          finite_field fields "percent",
          date_field fields "resetsAt" )
      with
      | Some status, Some percent, Some resets_at ->
          Some { percent; limited = status = "rate-limited"; resets_at }
      | _ -> None)
  | _ -> None

(* Console refuses budgets to a service account's key with 403,
   and it has no budgets. *)
let read_budgets service ~server ~credential =
  let url = server ^ "/api/policies/current-budgets" in
  let headers =
    ("accept", "application/json")
    :: Connect.console_headers ~access:(access_of credential)
         ~metadata:(metadata_of credential)
  in
  match service.http.get ~url ~headers with
  | Error cause ->
      Error
        (unavailable
           (Printf.sprintf "OpenCode Console budgets are unavailable: %s"
              cause))
  | Ok (403, _) -> Ok []
  | Ok (status, _) when status < 200 || status >= 300 ->
      Error
        (unavailable
           (Printf.sprintf
              "OpenCode Console budgets are unavailable: status %d" status))
  | Ok (_, body) -> (
      match Json.parse body with
      | Ok (Json.Array items) -> (
          let budgets =
            List.fold_right
              (fun item acc ->
                match (budget_of_json item, acc) with
                | Some budget, Some rest -> Some (budget :: rest)
                | _ -> None)
              items (Some [])
          in
          match budgets with
          | Some budgets -> Ok budgets
          | None ->
              Error
                (unavailable
                   "OpenCode Console budgets are unavailable: invalid \
                    response"))
      | _ ->
          Error
            (unavailable
               "OpenCode Console budgets are unavailable: invalid response"))

(* Go refuses (403) a workspace the member doesn't subscribe to
   Go in, which has no allowance to show. *)
let read_go service ~server ~credential ~workspace_id =
  let url = origin_of server ^ "/zen/go/v1/usage" in
  let headers =
    [
      ("accept", "application/json");
      ("authorization", "Bearer " ^ access_of credential);
      ("x-opencode-org-id", workspace_id);
    ]
  in
  match service.http.get ~url ~headers with
  | Error cause ->
      Error
        (unavailable
           (Printf.sprintf "OpenCode Go usage is unavailable: %s" cause))
  | Ok (403, _) -> Ok None
  | Ok (status, _) when status < 200 || status >= 300 ->
      Error
        (unavailable
           (Printf.sprintf "OpenCode Go usage is unavailable: status %d"
              status))
  | Ok (_, body) -> (
      let parsed =
        match Json.parse body with
        | Ok value -> (
            match Json.find "usage" value with
            | Some usage -> (
                match
                  ( Option.bind (Json.find "rolling" usage) meter_of_json,
                    Option.bind (Json.find "weekly" usage) meter_of_json,
                    Option.bind (Json.find "monthly" usage) meter_of_json )
                with
                | Some rolling, Some weekly, Some monthly ->
                    Some { rolling; weekly; monthly }
                | _ -> None)
            | None -> None)
        | Error _ -> None
      in
      match parsed with
      | Some go -> Ok (Some go)
      | None ->
          Error
            (unavailable
               "OpenCode Go usage is unavailable: invalid response"))

(* A Console config fetched before the workspace subscribed to Go
   still lacks its provider, so the first read that reports Go
   asks the provider plugin to reload, once a minute per
   workspace. *)
let announce service workspace_id =
  let now = service.now_ms () in
  match Hashtbl.find_opt service.announced workspace_id with
  | Some last when now - last < 60_000 -> ()
  | _ ->
      Hashtbl.replace service.announced workspace_id now;
      service.refresh "opencode"

let get service =
  match service.credential () with
  | Error message -> Error (unavailable message)
  | Ok None -> Ok None
  | Ok (Some (Credential.External _)) -> Ok None
  | Ok (Some credential) -> (
      let metadata = metadata_of credential in
      match List.assoc_opt "orgID" metadata with
      | Some (Json.String workspace_id) -> (
          let server = Connect.console_server metadata in
          match read_budgets service ~server ~credential with
          | Error _ as error -> error
          | Ok budgets -> (
              match read_go service ~server ~credential ~workspace_id with
              | Error _ as error -> error
              | Ok go ->
                  if go <> None then announce service workspace_id;
                  Ok
                    (Some
                       {
                         workspace_id;
                         workspace_name =
                           (match List.assoc_opt "orgName" metadata with
                           | Some (Json.String name) -> Some name
                           | _ -> None);
                         usage_url =
                           Printf.sprintf "%s/%s/activity/overview" server
                             workspace_id;
                         go;
                         budgets;
                       })))
      | _ -> Ok None)

(* --- schema/usage-limits.ts Info JSON (the usage.limits wire
   shape): workspace{id,name?,usageURL}, go?{rolling,weekly,
   monthly} meters {percent,limited,resetsAt ms}, budgets[] with
   money as plain dollar numbers and resetsAt as epoch ms.
   Optional fields are omitted, never null. --- *)

let number value =
  if Float.is_integer value && Float.abs value < 9.007199254740992e15
  then Json.Number (Printf.sprintf "%.0f" value)
  else Json.Number (Printf.sprintf "%.17g" value)

let meter_to_json (meter : meter) =
  Json.Object
    [
      ("percent", number meter.percent);
      ("limited", Json.Bool meter.limited);
      ("resetsAt", Json.Number (string_of_int meter.resets_at));
    ]

let budget_to_json (budget : budget) =
  Json.Object
    ([
       ("id", Json.String budget.id);
       ("limit", number budget.limit);
       ("spent", number budget.spent);
       ("scope", Json.String budget.scope);
       ("per", Json.String budget.per);
       ("coverage", Json.String budget.coverage);
       ( "models",
         Json.Array
           (List.map
              (fun (model : budget_model) ->
                Json.Object
                  ([
                     ("providerID", Json.String model.provider_id);
                     ("modelID", Json.String model.model_id);
                     ("name", Json.String model.name);
                   ]
                  @
                  match model.spent with
                  | Some spent -> [ ("spent", number spent) ]
                  | None -> []))
              budget.models) );
       ( "vendors",
         Json.Array (List.map (fun name -> Json.String name) budget.vendors) );
     ]
    @ (match budget.input_price_at_least with
       | Some price -> [ ("inputPriceAtLeast", number price) ]
       | None -> [])
    @ [
        ("picked", Json.Bool budget.picked);
        ("shared", Json.Bool budget.shared);
        ("resetsAt", Json.Number (string_of_int budget.resets_at));
      ])

let info_to_json (info : info) =
  Json.Object
    ([
       ( "workspace",
         Json.Object
           ([
              ("id", Json.String info.workspace_id);
            ]
           @ (match info.workspace_name with
              | Some name -> [ ("name", Json.String name) ]
              | None -> [])
           @ [ ("usageURL", Json.String info.usage_url) ]) );
     ]
    @ (match info.go with
       | Some go ->
           [
             ( "go",
               Json.Object
                 [
                   ("rolling", meter_to_json go.rolling);
                   ("weekly", meter_to_json go.weekly);
                   ("monthly", meter_to_json go.monthly);
                 ] );
           ]
       | None -> [])
    @ [
        ( "budgets",
          Json.Array (List.map budget_to_json info.budgets) );
      ])

(* resetsAt is a finite f64 on the wire (schema Instant); the
   dialogs read it as i64, saturating, so a value past the int
   range keeps its sign and magnitude class here instead of
   wrapping through int_of_float to the epoch -- the usage
   dialog then reads it as Invalid Date, as dialogs/usage.rs
   format_reset does *)
let resets_at_of_wire value =
  if value >= float_of_int max_int then max_int
  else if value <= float_of_int min_int then min_int
  else int_of_float value

let meter_of_wire = function
  | Json.Object fields -> (
      match
        ( finite_field fields "percent",
          bool_field fields "limited",
          finite_field fields "resetsAt" )
      with
      | Some percent, Some limited, Some resets_at
        when percent >= 0. && percent <= 100. ->
          Some
            { percent; limited; resets_at = resets_at_of_wire resets_at }
      | _ -> None)
  | _ -> None

let budget_of_wire = function
  | Json.Object fields ->
      let models =
        match List.assoc_opt "models" fields with
        | Some (Json.Array items) ->
            List.fold_right
              (fun item acc ->
                match (item, acc) with
                | Json.Object model, Some rest -> (
                    match
                      ( string_field model "providerID",
                        string_field model "modelID",
                        string_field model "name" )
                    with
                    | Some provider_id, Some model_id, Some name ->
                        Some
                          ({
                             provider_id;
                             model_id;
                             name;
                             spent = finite_field model "spent";
                           }
                          :: rest)
                    | _ -> None)
                | _ -> None)
              items (Some [])
        | _ -> None
      in
      let vendors =
        match List.assoc_opt "vendors" fields with
        | Some (Json.Array items) ->
            List.fold_right
              (fun item acc ->
                match (Json.as_string item, acc) with
                | Some name, Some rest -> Some (name :: rest)
                | _ -> None)
              items (Some [])
        | _ -> None
      in
      (match
         ( string_field fields "id",
           finite_field fields "limit",
           finite_field fields "spent",
           literal_field fields "scope" [ "each"; "combined" ],
           literal_field fields "per" [ "set"; "model" ],
           literal_field fields "coverage" [ "all"; "models" ],
           models,
           vendors,
           bool_field fields "picked",
           bool_field fields "shared",
           finite_field fields "resetsAt" )
       with
      | ( Some id,
          Some limit,
          Some spent,
          Some scope,
          Some per,
          Some coverage,
          Some models,
          Some vendors,
          Some picked,
          Some shared,
          Some resets_at ) ->
          Some
            {
              id;
              limit;
              spent;
              scope;
              per;
              coverage;
              models;
              vendors;
              input_price_at_least =
                finite_field fields "inputPriceAtLeast";
              picked;
              shared;
              resets_at = resets_at_of_wire resets_at;
            }
      | _ -> None)
  | _ -> None

let info_of_json = function
  | Json.Object fields -> (
      let workspace =
        match List.assoc_opt "workspace" fields with
        | Some (Json.Object workspace) -> (
            match
              ( string_field workspace "id",
                string_field workspace "usageURL" )
            with
            | Some id, Some usage_url ->
                Some (id, string_field workspace "name", usage_url)
            | _ -> None)
        | _ -> None
      in
      let go =
        match List.assoc_opt "go" fields with
        | None -> Some None
        | Some (Json.Object windows) -> (
            match
              ( Option.bind (List.assoc_opt "rolling" windows)
                  meter_of_wire,
                Option.bind (List.assoc_opt "weekly" windows)
                  meter_of_wire,
                Option.bind (List.assoc_opt "monthly" windows)
                  meter_of_wire )
            with
            | Some rolling, Some weekly, Some monthly ->
                Some (Some { rolling; weekly; monthly })
            | _ -> None)
        | Some _ -> None
      in
      let budgets =
        match List.assoc_opt "budgets" fields with
        | Some (Json.Array items) ->
            List.fold_right
              (fun item acc ->
                match (budget_of_wire item, acc) with
                | Some budget, Some rest -> Some (budget :: rest)
                | _ -> None)
              items (Some [])
        | _ -> None
      in
      match (workspace, go, budgets) with
      | Some (workspace_id, workspace_name, usage_url), Some go, Some budgets
        ->
          Some { workspace_id; workspace_name; usage_url; go; budgets }
      | _ -> None)
  | _ -> None

(* Signed in to Console for usage purposes: an active opencode
   credential that is not external and names a workspace
   (usage-limits.ts get() returning undefined otherwise). *)
let signed_in = function
  | None | Some (Credential.External _) -> false
  | Some credential -> (
      match List.assoc_opt "orgID" (metadata_of credential) with
      | Some (Json.String _) -> true
      | _ -> false)

(* The production transport: Http_engine GET with the 15 second
   overall deadline usage-limits.ts puts on the pair of reads
   (each read carries it here; they run sequentially). *)
let engine_http : http =
  {
    get =
      (fun ~url ~headers ->
        let curl_argv _config =
          [ "curl"; "-sSL"; "-i"; "--max-time"; "15" ]
          @ List.concat_map
              (fun (name, value) -> [ "-H"; name ^ ": " ^ value ])
              headers
          @ [ url ]
        in
        match
          Http_engine.request ~method_:"GET" ~url ~headers ~body:None
            ~redirects:5 ~curl_argv
            ~deadline:(Unix.gettimeofday () +. 15.0)
            ()
        with
        | Error message -> Error message
        | Ok collected when collected.timed_out ->
            Error "OpenCode Console usage limits timed out"
        | Ok collected -> (
            let rec final raw =
              match Http_engine.split_head raw with
              | Some (status, _headers, body)
                when status >= 300 && status < 400
                     && String.length body >= 5
                     && String.sub body 0 5 = "HTTP/" ->
                  final body
              | other -> other
            in
            match final collected.raw with
            | Some (status, _headers, body) -> Ok (status, body)
            | None ->
                Error
                  (let stderr = String.trim collected.stderr in
                   if stderr <> "" then stderr
                   else "usage limits request failed")));
  }

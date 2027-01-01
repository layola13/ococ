(* User-set token prices for the sidebar Token usage detail
   (user 2026-12-31): relay models carry no catalog price, so
   Cost read $0.00. Clicking the Token usage title (or a model
   row) opens a panel to set per-model prices; the sidebar
   then recomputes Cost from the session's step usage.

   Prices are per million tokens, in the chosen currency,
   with an optional context tier (the pricing-page ">272K"
   shape: once a step's context passes the threshold, the
   tier rates apply to that whole step). Token semantics
   match Session_usage.calculate_cost: [input] is the
   non-cached input only, [output] excludes reasoning
   (billed at the output rate together with reasoning),
   cache read/write are separate, and the tier is judged on
   the step context = input + cache_read + cache_write --
   exactly the catalog tier rule, so a hand-set price and a
   catalog price never double-count cache or reasoning.

   Persistence: token-prices.json in the config directory
   (Platform.Paths.config, OPENCODE_CONFIG_DIR honored like
   cli.json), keyed by "provider/model":
     {"models":{"cxu-4-subq/group/model":
       {"currency":"CNY","input":0.96,"output":4.8,
        "cacheRead":0.048,"cacheWrite":1.2,
        "tier":{"threshold":272000,"input":1.92,
                "output":7.2,"cacheRead":0.096,
                "cacheWrite":2.4}}}}
   A hand-set price overrides the catalog cost for that
   model; clearing it restores the catalog cost. *)

type currency = CNY | USD

let currency_symbol = function CNY -> "\u{00a5}" | USD -> "$"
let currency_code = function CNY -> "CNY" | USD -> "USD"

let currency_of_code = function
  | "CNY" | "RMB" -> Some CNY
  | "USD" -> Some USD
  | _ -> None

type rates = {
  input : float; (* per million tokens *)
  output : float;
  cache_read : float;
  cache_write : float;
}

let zero_rates =
  { input = 0.; output = 0.; cache_read = 0.; cache_write = 0. }

(* Where a price came from (user 2026-12-31): hand-set in
   the panel, or fetched from OpenRouter's public model
   list. A fetch never overwrites a manual price; editing
   a fetched price in the panel and saving makes it manual. *)
type source = Manual | Openrouter

type price = {
  currency : currency;
  base : rates;
  tier : (float * rates) option; (* context threshold, tier rates *)
  source : source;
  fetched_at : float option; (* unix time, Openrouter only *)
}

let default_price =
  {
    currency = CNY;
    base = zero_rates;
    tier = None;
    source = Manual;
    fetched_at = None;
  }

let finite_nonneg value =
  if Float.is_finite value && value >= 0. then value else 0.

(* One assistant step at [price]. Tier selection mirrors
   Session_usage.calculate_cost: context strictly greater
   than the threshold takes the tier rates for the step. *)
(* Per-component step cost (input, cache read, cache write,
   output incl. reasoning) so web stats can show the same
   breakdown the sidebar price book implies. *)
let step_cost_parts price ~input ~output ~reasoning ~cache_read
    ~cache_write =
  let context = input +. cache_read +. cache_write in
  let rates =
    match price.tier with
    | Some (threshold, tier_rates) when context > threshold -> tier_rates
    | _ -> price.base
  in
  ( input *. finite_nonneg rates.input /. 1_000_000.,
    cache_read *. finite_nonneg rates.cache_read /. 1_000_000.,
    cache_write *. finite_nonneg rates.cache_write /. 1_000_000.,
    (output +. reasoning) *. finite_nonneg rates.output /. 1_000_000. )

let step_cost price ~input ~output ~reasoning ~cache_read ~cache_write =
  let a, b, c, d =
    step_cost_parts price ~input ~output ~reasoning ~cache_read
      ~cache_write
  in
  a +. b +. c +. d

(* Panel numeric input: non-negative finite decimal, grouped
   commas and surrounding space tolerated; empty/invalid is
   None so the panel can refuse with a message instead of
   silently saving 0. *)
let parse_amount text =
  let text =
    String.trim text
    |> String.split_on_char ','
    |> String.concat ""
  in
  if text = "" then None
  else
    match float_of_string_opt text with
    | Some value when Float.is_finite value && value >= 0. -> Some value
    | _ -> None

(* Amount text for prefilling panel fields: plain decimal
   without grouping or trailing zeros (0.048, 272000). *)
let amount_text value =
  if value = Float.round value && abs_float value < 1e15 then
    Printf.sprintf "%.0f" value
  else
    let text = Printf.sprintf "%.10f" value in
    let rec trim i =
      if i > 0 && text.[i - 1] = '0' then trim (i - 1) else i
    in
    let stop = trim (String.length text) in
    let stop =
      if stop > 0 && text.[stop - 1] = '.' then stop - 1 else stop
    in
    String.sub text 0 stop

(* Money with the price's currency symbol: grouped, two
   decimals; a positive sub-cent amount reads "<¥0.01"
   instead of a misleading ¥0.00 (format_dollars caliber). *)
let format_money currency amount =
  let symbol = currency_symbol currency in
  if amount > 0. && amount < 0.01 then "<" ^ symbol ^ "0.01"
  else
    let sign = if amount < 0. then "-" else "" in
    let cents = Float.round (abs_float amount *. 100.) in
    let whole = Float.floor (cents /. 100.) in
    let rest = int_of_float (cents -. (whole *. 100.)) in
    Printf.sprintf "%s%s%s.%02d" sign symbol
      (Tui_util.grouped_float whole) rest

(* Totals across models keep currencies separate (never add
   ¥ and $ together): "¥12.34 + $5.00", CNY first, zero
   currencies dropped unless everything is zero. *)
let format_totals totals =
  let amount currency =
    Option.value (List.assoc_opt currency totals) ~default:0.
  in
  let parts =
    List.filter_map
      (fun currency ->
        let value = amount currency in
        if value = 0. then None
        else Some (format_money currency value))
      [ CNY; USD ]
  in
  match parts with [] -> format_money USD 0. | _ -> String.concat " + " parts

(* --- persistence --- *)

let file_path () =
  Filename.concat (Platform.Paths.current ()).Platform.Paths.config
    "token-prices.json"

let rates_to_json (rates : rates) =
  [
    ("input", Json.Number (amount_text rates.input));
    ("output", Json.Number (amount_text rates.output));
    ("cacheRead", Json.Number (amount_text rates.cache_read));
    ("cacheWrite", Json.Number (amount_text rates.cache_write));
  ]

let price_to_json price =
  Json.Object
    (("currency", Json.String (currency_code price.currency))
    :: ("source",
        Json.String
          (match price.source with
           | Manual -> "manual"
           | Openrouter -> "openrouter"))
    :: (match price.fetched_at with
        | Some at -> [ ("fetchedAt", Json.Number (amount_text at)) ]
        | None -> [])
    @ rates_to_json price.base
    @ (match price.tier with
       | None -> []
       | Some (threshold, tier_rates) ->
           [
             ( "tier",
               Json.Object
                 (("threshold", Json.Number (amount_text threshold))
                 :: rates_to_json tier_rates) );
           ]))

let rates_of_json json =
  let field name =
    match Option.bind (Json.find name json) Json.as_float with
    | Some value -> finite_nonneg value
    | None -> 0.
  in
  {
    input = field "input";
    output = field "output";
    cache_read = field "cacheRead";
    cache_write = field "cacheWrite";
  }

let price_of_json json =
  match json with
  | Json.Object _ ->
      let currency =
        Option.bind (Json.find "currency" json) Json.as_string
        |> Option.map currency_of_code
        |> Option.join
        |> Option.value ~default:USD
      in
      let tier =
        match Json.find "tier" json with
        | Some (Json.Object _ as tier_json) -> (
            match
              Option.bind (Json.find "threshold" tier_json) Json.as_float
            with
            | Some threshold when threshold > 0. ->
                Some (threshold, rates_of_json tier_json)
            | _ -> None)
        | _ -> None
      in
      let source =
        match Option.bind (Json.find "source" json) Json.as_string with
        | Some "openrouter" -> Openrouter
        | _ -> Manual (* pre-source files are hand-set *)
      in
      let fetched_at =
        Option.bind (Json.find "fetchedAt" json) Json.as_float
      in
      Some { currency; base = rates_of_json json; tier; source; fetched_at }
  | _ -> None

type store = (string * price) list

let store_of_json = function
  | Json.Object _ as json -> (
      match Json.find "models" json with
      | Some (Json.Object models) ->
          List.filter_map
            (fun (model, value) ->
              Option.map (fun price -> (model, price)) (price_of_json value))
            models
      | _ -> [])
  | _ -> []

let store_to_json store =
  Json.Object
    [
      ( "models",
        Json.Object
          (List.map (fun (model, price) -> (model, price_to_json price)) store)
      );
    ]

let read_file path =
  try
    let channel = open_in_bin path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr channel)
      (fun () ->
        let length = in_channel_length channel in
        really_input_string channel length)
    |> Option.some
  with _ -> None

let load ?path () : store =
  let path = Option.value path ~default:(file_path ()) in
  match read_file path with
  | None -> []
  | Some text -> (
      match Json.parse text with
      | Ok json -> store_of_json json
      | Error _ -> [])

let save ?path store =
  let path = Option.value path ~default:(file_path ()) in
  let directory = Filename.dirname path in
  (try
     if not (Sys.file_exists directory) then
       Unix.mkdir directory 0o755
   with _ -> ());
  let tmp = path ^ ".tmp" in
  let channel = open_out_bin tmp in
  Fun.protect
    ~finally:(fun () -> close_out_noerr channel)
    (fun () ->
      output_string channel (Json.to_string_pretty (store_to_json store));
      output_char channel '\n');
  Unix.rename tmp path

let find store model = List.assoc_opt model store

let set store model price =
  (model, price) :: List.remove_assoc model store

let remove store model = List.remove_assoc model store

(* The sidebar refresh runs on the drive tick; re-reading and
   re-parsing the price file there would be waste, so the
   parsed store is cached on (path, mtime, size) and only
   reloaded when the file actually changes (panel save,
   hand edit, another instance). *)
let cache : (string * float * int * store) option ref = ref None

let load_cached ?path () : store =
  let path = Option.value path ~default:(file_path ()) in
  let stamp =
    try
      let stat = Unix.stat path in
      Some (stat.Unix.st_mtime, stat.Unix.st_size)
    with _ -> None
  in
  match (stamp, !cache) with
  | Some (mtime, size), Some (cached_path, cached_mtime, cached_size, store)
    when cached_path = path && cached_mtime = mtime && cached_size = size ->
      store
  | _ ->
      let store = load ~path () in
      cache :=
        Option.map (fun (mtime, size) -> (path, mtime, size, store)) stamp;
      store

let invalidate_cache () = cache := None

(* --- OpenRouter price fetch (user 2026-12-31) ---

   The public endpoint needs no API key:
   https://openrouter.ai/api/v1/models (~490 models).
   pricing is USD per single token as strings (prompt /
   completion / input_cache_read / input_cache_write);
   times 1e6 gives $/M. pricing.overrides carries
   long-context tiers (min_prompt_tokens, 272000 most
   common) and a few time-of-day prices (utc_days, ignored
   here). The endpoint has no popularity field and its
   order is newest-first (verified 2026-12-31; order/sort
   query params do not change it), so the "top 100" is an
   explainable approximation, never an official ranking:
   big-vendor prefixes only, variants/aliases/sentinels
   excluded, per-vendor quotas (below) filled in endpoint
   order, shortfalls backfilled round-robin in vendor
   order. Fetched prices are USD with source=openrouter;
   a fetch never overwrites a manual price, and saving an
   edited fetched price in the panel makes it manual. *)

type openrouter_entry = { or_id : string; or_name : string; or_price : price }

let openrouter_url = "https://openrouter.ai/api/v1/models"

(* Popularity approximation (user correction 2026-12-31:
   the top 100 is over ALL models, big vendors included
   and guaranteed, not filtered to big vendors only).
   The endpoint has no popularity field, so each eligible
   model scores: vendor prominence weight (big vendors
   higher, unknown vendors 18) + recency (endpoint order
   is newest-first) + Artificial Analysis intelligence
   index when present + context-length bonus - penalties
   for preview/guard/embed-style variants and dated
   suffixes. Selection: big-vendor floors first (common
   models guaranteed), then global score order with a
   per-vendor cap of 12 so one vendor cannot fill the
   list. This is an explainable approximation, never an
   official OpenRouter popularity ranking. *)
let openrouter_vendor_weights =
  [
    ("openai", 50.);
    ("anthropic", 49.);
    ("google", 48.);
    ("deepseek", 46.);
    ("moonshotai", 45.);
    ("z-ai", 44.);
    ("minimax", 43.);
    ("meta", 42.);
    ("meta-llama", 42.);
    ("x-ai", 41.);
    ("qwen", 40.);
    ("mistralai", 38.);
    ("cohere", 35.);
    ("amazon", 34.);
    ("microsoft", 33.);
    ("nvidia", 32.);
    ("bytedance-seed", 31.);
    ("tencent", 30.);
    ("baidu", 28.);
    ("stepfun", 27.);
    ("xiaomi", 26.);
    ("perplexity", 25.);
  ]

(* guaranteed minimum per big vendor in the top 100 *)
let openrouter_vendor_floors =
  [
    ("openai", 6);
    ("anthropic", 5);
    ("google", 5);
    ("deepseek", 4);
    ("qwen", 4);
    ("moonshotai", 3);
    ("z-ai", 3);
    ("minimax", 3);
    ("meta", 2);
    ("meta-llama", 1);
    ("x-ai", 3);
    ("mistralai", 3);
  ]

let vendor_of_id id =
  match String.index_opt id '/' with
  | Some i -> String.sub id 0 i
  | None -> id

let per_million value = value *. 1_000_000.

(* One pricing object (base or override) to rates; missing
   cache prices are 0 (hand-editable), missing prompt /
   completion fall back to [fallback] for overrides. *)
(* pricing values are strings ("0.000002"), overrides'
   min_prompt_tokens is a number: accept both *)
let pricing_float json =
  match json with
  | Json.Number _ -> Json.as_float json
  | Json.String text -> float_of_string_opt (String.trim text)
  | _ -> None

let rates_of_pricing ?fallback pricing =
  let field name fallback_value =
    match Option.bind (Json.find name pricing) pricing_float with
    | Some value when value >= 0. -> per_million value
    | _ -> fallback_value
  in
  let fb = Option.value fallback ~default:zero_rates in
  {
    input = field "prompt" fb.input;
    output = field "completion" fb.output;
    cache_read = field "input_cache_read" 0.;
    cache_write = field "input_cache_write" 0.;
  }

let entry_of_model_json ~fetched_at json =
  match Option.bind (Json.find "id" json) Json.as_string with
  | None -> None
  | Some id ->
      let pricing = Json.find "pricing" json in
      let amount name =
        Option.bind pricing (fun p ->
            Option.bind (Json.find name p) pricing_float)
      in
      let text_only =
        match Json.find "architecture" json with
        | Some architecture -> (
            match
              Option.bind
                (Json.find "output_modalities" architecture)
                Json.as_array
            with
            | Some [ Json.String "text" ] -> true
            | Some _ -> false
            | None -> true)
        | None -> true
      in
      (* exclude ~ aliases, :free/:batch/:nitro/:tee variants,
         sentinel -1 / zero prices, non-text-output models *)
      if
        String.starts_with ~prefix:"~" id
        || String.contains id ':'
        || not text_only
      then None
      else
        match (amount "prompt", amount "completion", pricing) with
        | Some prompt, Some completion, Some pricing
          when prompt > 0. && completion > 0. ->
            let base = rates_of_pricing pricing in
            (* long-context tier: lowest min_prompt_tokens
               override; time-of-day overrides ignored *)
            let tier =
              match
                Option.bind (Json.find "overrides" pricing) Json.as_array
              with
              | None -> None
              | Some overrides ->
                  let tiers =
                    List.filter_map
                      (fun override ->
                        match
                          Option.bind
                            (Json.find "min_prompt_tokens" override)
                            pricing_float
                        with
                        | Some threshold when threshold > 0. ->
                            Some
                              ( threshold,
                                rates_of_pricing ~fallback:base override )
                        | _ -> None)
                      overrides
                  in
                  (match
                     List.sort
                       (fun (a, _) (b, _) -> Float.compare a b)
                       tiers
                   with
                   | first :: _ -> Some first
                   | [] -> None)
            in
            Some
              {
                or_id = id;
                or_name =
                  Option.bind (Json.find "name" json) Json.as_string
                  |> Option.value ~default:id;
                or_price =
                  {
                    currency = USD;
                    base;
                    tier;
                    source = Openrouter;
                    fetched_at = Some fetched_at;
                  };
              }
        | _ -> None

let popularity_score ~position json entry =
  let vendor = vendor_of_id entry.or_id in
  let weight =
    Option.value (List.assoc_opt vendor openrouter_vendor_weights)
      ~default:18.
  in
  let recency = max 0. (40. -. (float_of_int position /. 12.)) in
  let intelligence =
    match Json.find "benchmarks" json with
    | Some benchmarks -> (
        match Json.find "artificial_analysis" benchmarks with
        | Some analysis -> (
            match
              Option.bind (Json.find "intelligence_index" analysis)
                pricing_float
            with
            | Some index -> min 25. (index /. 2.)
            | None -> 0.)
        | None -> 0.)
    | None -> 0.
  in
  let context_bonus =
    match Option.bind (Json.find "context_length" json) pricing_float with
    | Some context when context > 32768. ->
        min 6. (log (context /. 32768.) /. log 2.)
    | _ -> 0.
  in
  let name = String.lowercase_ascii entry.or_id in
  let contains needle =
    let rec go i =
      i + String.length needle <= String.length name
      && (String.sub name i (String.length needle) = needle || go (i + 1))
    in
    go 0
  in
  let penalty =
    List.fold_left
      (fun acc bad -> if contains bad then acc +. 15. else acc)
      0.
      [
        "preview";
        "experimental";
        "beta";
        "guard";
        "embed";
        "ocr";
        "tts";
        "rerank";
        "classifier";
        "-image";
        "-audio";
        "-video";
      ]
  in
  let dated_penalty =
    let length = String.length name in
    let digits_from i =
      let rec go j =
        j >= length || (name.[j] >= '0' && name.[j] <= '9' && go (j + 1))
      in
      go i
    in
    if
      (length > 9 && name.[length - 9] = '-' && digits_from (length - 8))
      || (length > 5 && name.[length - 5] = '-' && digits_from (length - 4))
    then 5.
    else 0.
  in
  weight +. recency +. intelligence +. context_bonus -. penalty
  -. dated_penalty

(* Parse the endpoint body and select the top 100 over all
   eligible models by popularity score (see weights
   above), big-vendor floors guaranteed, per-vendor cap
   12. Presented in score (approximate popularity) order. *)
let openrouter_top100 ~fetched_at body =
  match Json.parse body with
  | Error error -> Error ("OpenRouter response parse failed: " ^ error.message)
  | Ok json -> (
      match Option.bind (Json.find "data" json) Json.as_array with
      | None -> Error "OpenRouter response has no data array"
      | Some models ->
          let scored =
            List.filter_map
              (fun (position, model) ->
                Option.map
                  (fun entry ->
                    (popularity_score ~position model entry, entry))
                  (entry_of_model_json ~fetched_at model))
              (List.mapi (fun i model -> (i, model)) models)
            |> List.sort (fun (a, _) (b, _) -> Float.compare b a)
          in
          let selected = Hashtbl.create 128 in
          let counts = Hashtbl.create 32 in
          let take entry =
            if not (Hashtbl.mem selected entry.or_id) then (
              Hashtbl.replace selected entry.or_id entry;
              let vendor = vendor_of_id entry.or_id in
              Hashtbl.replace counts vendor
                (Option.value (Hashtbl.find_opt counts vendor) ~default:0
                + 1))
          in
          (* big-vendor floors: their highest-scored models *)
          List.iter
            (fun (vendor, floor) ->
              scored
              |> List.filter (fun (_, e) -> vendor_of_id e.or_id = vendor)
              |> List.filteri (fun i _ -> i < floor)
              |> List.iter (fun (_, entry) -> take entry))
            openrouter_vendor_floors;
          List.iter
            (fun (_, entry) ->
              if Hashtbl.length selected < 100 then
                let vendor = vendor_of_id entry.or_id in
                let count =
                  Option.value (Hashtbl.find_opt counts vendor) ~default:0
                in
                if count < 12 then take entry)
            scored;
          Ok
            ( List.length models,
              scored
              |> List.filter_map (fun (_, entry) ->
                     if Hashtbl.mem selected entry.or_id then Some entry
                     else None) ))

(* Merge fetched entries into the store: manual prices are
   never overwritten; stale openrouter entries are replaced
   by the fresh set. Returns (store, added, skipped_manual). *)
let merge_openrouter store entries =
  let manual =
    List.filter (fun (_, price) -> price.source = Manual) store
  in
  let added = ref 0 and skipped = ref 0 in
  let fetched =
    List.filter_map
      (fun entry ->
        if List.mem_assoc entry.or_id manual then (
          incr skipped;
          None)
        else (
          incr added;
          Some (entry.or_id, entry.or_price)))
      entries
  in
  (manual @ fetched, !added, !skipped)

(* --- model-name matching --- *)

(* lowercase alphanumerics only, trailing date segment
   dropped: claude-sonnet-4.5 / claude-sonnet-4-5-20250929,
   deepseek-v4.1-flash / deepseek-v4.1-flash-1017 (MMDD)
   and GPT_5.2 / gpt-5.2 normalize together. The date must
   be its own separator-delimited segment (8-digit
   YYYYMMDD, 6-digit YYMMDD, or 4-digit MMDD with a valid
   month/day) so a version number glued to the name is
   never eaten. *)
let normalize_model_name name =
  let segments =
    let buf = Buffer.create 16 in
    let acc = ref [] in
    let flush () =
      if Buffer.length buf > 0 then (
        acc := Buffer.contents buf :: !acc;
        Buffer.clear buf)
    in
    String.iter
      (fun c ->
        let c = Char.lowercase_ascii c in
        if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') then
          Buffer.add_char buf c
        else flush ())
      name;
    flush ();
    List.rev !acc
  in
  let is_digits text =
    text <> ""
    && (let rec loop i =
          i >= String.length text
          || (text.[i] >= '0' && text.[i] <= '9' && loop (i + 1))
        in
        loop 0)
  in
  let valid_month_day month day =
    month >= 1 && month <= 12 && day >= 1 && day <= 31
  in
  let is_date_segment segment =
    is_digits segment
    &&
    match String.length segment with
    | 8 ->
        valid_month_day
          (int_of_string (String.sub segment 4 2))
          (int_of_string (String.sub segment 6 2))
    | 6 ->
        valid_month_day
          (int_of_string (String.sub segment 2 2))
          (int_of_string (String.sub segment 4 2))
    | 4 ->
        valid_month_day
          (int_of_string (String.sub segment 0 2))
          (int_of_string (String.sub segment 2 2))
    | _ -> false
  in
  let segments =
    match List.rev segments with
    | last :: (_ :: _ as rest) when is_date_segment last ->
        List.rev rest
    | _ -> segments
  in
  String.concat "" segments

(* Last path segment: gateway keys are provider/group/model
   and sidebar keys provider/model, while price-book keys
   may be vendor/model -- the model id itself is always the
   final segment. Taking everything after the FIRST slash
   glued the group name onto the model and never matched
   (user 2026-12-31: Gateway Stats cost all $0.000000). *)
let model_suffix key =
  match String.rindex_opt key '/' with
  | Some i -> String.sub key (i + 1) (String.length key - i - 1)
  | None -> key

(* Exact key first; otherwise normalized suffix/full match
   (relay provider wrapping the same model id), manual
   prices preferred over fetched ones. *)
let find_for_model store key =
  match find store key with
  | Some _ as exact -> exact
  | None ->
      let wanted_suffix = normalize_model_name (model_suffix key) in
      let wanted_full = normalize_model_name key in
      let matches =
        List.filter
          (fun (name, _) ->
            normalize_model_name (model_suffix name) = wanted_suffix
            || normalize_model_name name = wanted_full)
          store
      in
      (match
         List.find_opt (fun (_, price) -> price.source = Manual) matches
       with
       | Some (_, price) -> Some price
       | None -> (
           match matches with (_, price) :: _ -> Some price | [] -> None))

(* --- fetched-list cache (offline reuse) --- *)

let openrouter_cache_path () =
  Filename.concat (Platform.Paths.current ()).Platform.Paths.config
    "openrouter-prices.json"

let save_openrouter_cache ?path ~fetched_at entries =
  let path = Option.value path ~default:(openrouter_cache_path ()) in
  let directory = Filename.dirname path in
  (try
     if not (Sys.file_exists directory) then Unix.mkdir directory 0o755
   with _ -> ());
  let json =
    Json.Object
      [
        ("fetchedAt", Json.Number (amount_text fetched_at));
        ( "models",
          Json.Array
            (List.map
               (fun entry ->
                 match price_to_json entry.or_price with
                 | Json.Object fields ->
                     Json.Object
                       (("id", Json.String entry.or_id)
                       :: ("name", Json.String entry.or_name)
                       :: fields)
                 | other -> other)
               entries) );
      ]
  in
  let tmp = path ^ ".tmp" in
  let channel = open_out_bin tmp in
  Fun.protect
    ~finally:(fun () -> close_out_noerr channel)
    (fun () ->
      output_string channel (Json.to_string_pretty json);
      output_char channel '\n');
  Unix.rename tmp path

let load_openrouter_cache ?path () =
  let path = Option.value path ~default:(openrouter_cache_path ()) in
  match read_file path with
  | None -> None
  | Some text -> (
      match Json.parse text with
      | Error _ -> None
      | Ok json ->
          let fetched_at =
            Option.bind (Json.find "fetchedAt" json) Json.as_float
            |> Option.value ~default:0.
          in
          (match Option.bind (Json.find "models" json) Json.as_array with
           | None -> None
           | Some models ->
               let entries =
                 List.filter_map
                   (fun model ->
                     match
                       ( Option.bind (Json.find "id" model) Json.as_string,
                         price_of_json model )
                     with
                     | Some id, Some price ->
                         Some
                           {
                             or_id = id;
                             or_name =
                               Option.bind (Json.find "name" model)
                                 Json.as_string
                               |> Option.value ~default:id;
                             or_price = price;
                           }
                     | _ -> None)
                   models
               in
               if entries = [] then None else Some (fetched_at, entries)))

(* --- fetch (existing transport: sqrequest/curl via
   Http_engine, same caliber as the models.dev catalog) --- *)

let fetch_openrouter ?url () =
  let url =
    match url with
    | Some url -> url
    | None -> (
        match Sys.getenv_opt "OPENCODE_OPENROUTER_MODELS_URL" with
        | Some url when url <> "" -> url
        | _ -> openrouter_url)
  in
  let headers =
    [ ("Accept", "application/json"); ("User-Agent", "opencode-fast/2.6.6 (+https://github.com/layola13/ococ)") ]
  in
  let curl_argv _config =
    "curl"
    :: [
         "-sS";
         "-i";
         "-L";
         "--max-redirs";
         "5";
         "--compressed";
         "--max-time";
         "20";
       ]
    @ List.concat_map (fun (name, value) -> [ "-H"; name ^ ": " ^ value ]) headers
    @ [ url ]
  in
  match
    Http_engine.request ~method_:"GET" ~url ~headers ~body:None ~redirects:5
      ~curl_argv ~deadline:(Unix.gettimeofday () +. 20.) ~split_head:true ()
  with
  | Error message -> Error message
  | Ok collected when collected.timed_out ->
      Error "OpenRouter fetch timed out after 20 seconds"
  | Ok collected when collected.status <> Unix.WEXITED 0 ->
      let err = String.trim collected.stderr in
      Error
        (if err <> "" then err
         else
           Printf.sprintf "OpenRouter fetch exited with code %d"
             (Http_engine.exit_code collected.status))
  | Ok collected -> (
      let parsed =
        match collected.head with
        | Some head -> (
            (* split_head caliber: head is its own string, the
               body is collected.raw *)
            match Http_engine.split_head (head ^ "\r\n\r\n") with
            | Some (status, _, _) -> Some (status, collected.raw)
            | None -> None)
        | None -> (
            match Http_engine.split_head collected.raw with
            | Some (status, _, body) -> Some (status, body)
            | None -> None)
      in
      match parsed with
      | Some (200, body) ->
          let fetched_at = Unix.gettimeofday () in
          (match openrouter_top100 ~fetched_at body with
           | Ok (total, entries) -> Ok (total, fetched_at, entries)
           | Error _ as error -> error)
      | Some (status, body) ->
          Error
            (Printf.sprintf "OpenRouter fetch HTTP %d: %s" status
               (String.trim
                  (if String.length body > 200 then String.sub body 0 200
                   else body)))
      | None ->
          let err = String.trim collected.stderr in
          Error
            (if err <> "" then err
             else "OpenRouter fetch: unparsable HTTP response"))

let format_fetched_at fetched_at =
  let tm = Unix.localtime fetched_at in
  Printf.sprintf "%04d-%02d-%02d %02d:%02d" (tm.Unix.tm_year + 1900)
    (tm.Unix.tm_mon + 1) tm.Unix.tm_mday tm.Unix.tm_hour tm.Unix.tm_min

(* --- automatic daily refresh (user 2026-12-31) ---

   Polite crawler caliber: at most one automatic fetch
   per day (cache older than 24h or missing), explicit
   User-Agent, failures silent with a 6h backoff persisted
   across restarts, manual prices never overwritten. The
   check runs on a background thread after the first
   frame (ticker) and when the price panel opens; the
   sidebar usage refresh (4Hz, mtime-cached store) picks
   the new prices up by itself, so Cost recomputes with
   no extra wiring. *)

let auto_refresh_interval = 24. *. 3600.
let auto_refresh_backoff = 6. *. 3600.

let cache_stale ~now = function
  | None -> true
  | Some fetched_at -> now -. fetched_at >= auto_refresh_interval

let openrouter_state_path () =
  Filename.concat (Platform.Paths.current ()).Platform.Paths.config
    "openrouter-prices-state.json"

type refresh_state = {
  last_attempt : float option;
  last_success : float option;
  last_error : string option;
}

let empty_refresh_state =
  { last_attempt = None; last_success = None; last_error = None }

let load_refresh_state ?path () =
  let path = Option.value path ~default:(openrouter_state_path ()) in
  match read_file path with
  | None -> empty_refresh_state
  | Some text -> (
      match Json.parse text with
      | Error _ -> empty_refresh_state
      | Ok json ->
          {
            last_attempt =
              Option.bind (Json.find "lastAttempt" json) Json.as_float;
            last_success =
              Option.bind (Json.find "lastSuccess" json) Json.as_float;
            last_error =
              Option.bind (Json.find "lastError" json) Json.as_string;
          })

let save_refresh_state ?path state =
  let path = Option.value path ~default:(openrouter_state_path ()) in
  let directory = Filename.dirname path in
  (try
     if not (Sys.file_exists directory) then Unix.mkdir directory 0o755
   with _ -> ());
  let fields =
    (match state.last_attempt with
     | Some at -> [ ("lastAttempt", Json.Number (amount_text at)) ]
     | None -> [])
    @ (match state.last_success with
       | Some at -> [ ("lastSuccess", Json.Number (amount_text at)) ]
       | None -> [])
    @ (match state.last_error with
       | Some error -> [ ("lastError", Json.String error) ]
       | None -> [])
  in
  let tmp = path ^ ".tmp" in
  let channel = open_out_bin tmp in
  Fun.protect
    ~finally:(fun () -> close_out_noerr channel)
    (fun () ->
      output_string channel (Json.to_string_pretty (Json.Object fields));
      output_char channel '\n');
  Unix.rename tmp path

let refresh_in_flight = ref false
let refresh_mutex = Mutex.create ()

(* Synchronous refresh body (also the test seam): fetch,
   merge (manual kept), persist store + cache + state.
   Failure keeps every old price and records the error. *)
let run_auto_refresh ?cache_path ?state_path ?store_path ~now ~fetch () =
  let state_path = Option.value state_path ~default:(openrouter_state_path ()) in
  let previous = load_refresh_state ~path:state_path () in
  save_refresh_state ~path:state_path
    { previous with last_attempt = Some now };
  match fetch () with
  | Error message ->
      save_refresh_state ~path:state_path
        {
          last_attempt = Some now;
          last_success = previous.last_success;
          last_error = Some message;
        };
      Error message
  | Ok (_total, fetched_at, entries) -> (
      try
        let store = load ?path:store_path () in
        let merged, _added, _skipped = merge_openrouter store entries in
        save ?path:store_path merged;
        save_openrouter_cache ?path:cache_path ~fetched_at entries;
        invalidate_cache ();
        save_refresh_state ~path:state_path
          {
            last_attempt = Some now;
            last_success = Some fetched_at;
            last_error = None;
          };
        Ok entries
      with exn ->
        let message = Printexc.to_string exn in
        save_refresh_state ~path:state_path
          {
            last_attempt = Some now;
            last_success = previous.last_success;
            last_error = Some message;
          };
        Error message)

(* Decide + spawn: stale cache and backoff elapsed and no
   refresh already running. Returns true when spawned. *)
let maybe_auto_refresh ?cache_path ?state_path ?store_path
    ?(now = Unix.gettimeofday ())
    ?(fetch = fun () -> fetch_openrouter ()) () =
  let cached_fetched_at =
    Option.map fst (load_openrouter_cache ?path:cache_path ())
  in
  let state = load_refresh_state ?path:state_path () in
  let backoff_elapsed =
    match state.last_attempt with
    | None -> true
    | Some attempt -> now -. attempt >= auto_refresh_backoff
  in
  if
    (not (cache_stale ~now cached_fetched_at))
    || not backoff_elapsed
  then false
  else
    let spawn =
      Mutex.lock refresh_mutex;
      let spawn = not !refresh_in_flight in
      if spawn then refresh_in_flight := true;
      Mutex.unlock refresh_mutex;
      spawn
    in
    if not spawn then false
    else (
      ignore
        (Thread.create
           (fun () ->
             Fun.protect
               ~finally:(fun () ->
                 Mutex.lock refresh_mutex;
                 refresh_in_flight := false;
                 Mutex.unlock refresh_mutex)
               (fun () ->
                 ignore
                   (run_auto_refresh ?cache_path ?state_path ?store_path
                      ~now ~fetch ())))
           ());
      true)

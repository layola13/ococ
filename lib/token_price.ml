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

type price = {
  currency : currency;
  base : rates;
  tier : (float * rates) option; (* context threshold, tier rates *)
}

let default_price = { currency = CNY; base = zero_rates; tier = None }

let finite_nonneg value =
  if Float.is_finite value && value >= 0. then value else 0.

(* One assistant step at [price]. Tier selection mirrors
   Session_usage.calculate_cost: context strictly greater
   than the threshold takes the tier rates for the step. *)
let step_cost price ~input ~output ~reasoning ~cache_read ~cache_write =
  let context = input +. cache_read +. cache_write in
  let rates =
    match price.tier with
    | Some (threshold, tier_rates) when context > threshold -> tier_rates
    | _ -> price.base
  in
  (input *. finite_nonneg rates.input
  +. ((output +. reasoning) *. finite_nonneg rates.output)
  +. (cache_read *. finite_nonneg rates.cache_read)
  +. (cache_write *. finite_nonneg rates.cache_write))
  /. 1_000_000.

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
    :: rates_to_json price.base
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
      Some { currency; base = rates_of_json json; tier }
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

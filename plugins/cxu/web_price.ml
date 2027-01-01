(* Token-price view for the cxu web backend. The price
   book itself is host logic (manual prices + OpenRouter
   fetch, token-prices.json) and is NOT copied into the
   plugin: load_cached asks the host generic query
   /__plugin-web/token-prices, which returns every entry
   with its host-normalized names; this module only keeps
   the resolved entries, matches a model key against the
   normalized names (exact key first, then normalized
   suffix/full, manual over fetched -- the host
   find_for_model caliber), and does the per-step
   arithmetic and money formatting the gateway/usage
   aggregation needs. Name normalization for arbitrary
   relay rate names also goes to the host
   (POST /__plugin-web/normalize), memoized. *)

type currency = CNY | USD

let currency_code = function CNY -> "CNY" | USD -> "USD"
let currency_symbol = function CNY -> "\u{00a5}" | USD -> "$"

type rates = {
  input : float;
  output : float;
  cache_read : float;
  cache_write : float;
}

type source = Manual | Openrouter

type price = {
  currency : currency;
  base : rates;
  tier : (float * rates) option;
  source : source;
}

type entry = {
  key : string;
  normalized : string;
  normalized_suffix : string;
  entry_price : price;
}

type store = entry list

let finite_nonneg value =
  if Float.is_finite value && value >= 0. then value else 0.

let step_cost_parts price ~input ~output ~reasoning ~cache_read
    ~cache_write =
  let context = input +. cache_read +. cache_write in
  let rates =
    match price.tier with
    | Some (threshold, tier_rates) when context > threshold ->
        tier_rates
    | _ -> price.base
  in
  ( input *. finite_nonneg rates.input /. 1_000_000.,
    cache_read *. finite_nonneg rates.cache_read /. 1_000_000.,
    cache_write *. finite_nonneg rates.cache_write /. 1_000_000.,
    (output +. reasoning) *. finite_nonneg rates.output /. 1_000_000. )

let step_cost price ~input ~output ~reasoning ~cache_read ~cache_write =
  let context = input +. cache_read +. cache_write in
  let rates =
    match price.tier with
    | Some (threshold, tier_rates) when context > threshold ->
        tier_rates
    | _ -> price.base
  in
  (input *. finite_nonneg rates.input
  +. ((output +. reasoning) *. finite_nonneg rates.output)
  +. (cache_read *. finite_nonneg rates.cache_read)
  +. (cache_write *. finite_nonneg rates.cache_write))
  /. 1_000_000.

let grouped_float value =
  let text = Printf.sprintf "%.0f" value in
  let len = String.length text in
  let buf = Buffer.create (len + (len / 3)) in
  String.iteri
    (fun i c ->
      if i > 0 && (len - i) mod 3 = 0 then Buffer.add_char buf ',';
      Buffer.add_char buf c)
    text;
  Buffer.contents buf

let format_money currency amount =
  let symbol = currency_symbol currency in
  if amount > 0. && amount < 0.01 then "<" ^ symbol ^ "0.01"
  else
    let sign = if amount < 0. then "-" else "" in
    let cents = Float.round (abs_float amount *. 100.) in
    let whole = Float.floor (cents /. 100.) in
    let rest = int_of_float (cents -. (whole *. 100.)) in
    Printf.sprintf "%s%s%s.%02d" sign symbol (grouped_float whole)
      rest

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
  match parts with
  | [] -> format_money USD 0.
  | _ -> String.concat " + " parts

let rates_of_json json =
  let num name =
    Option.value
      (Option.bind (Json.find name json) Json.as_float)
      ~default:0.
  in
  {
    input = num "input";
    output = num "output";
    cache_read = num "cacheRead";
    cache_write = num "cacheWrite";
  }

let entry_of_json json =
  let str name =
    match Json.find name json with
    | Some (Json.String value) -> value
    | _ -> ""
  in
  {
    key = str "key";
    normalized = str "normalized";
    normalized_suffix = str "normalizedSuffix";
    entry_price =
      {
        currency =
          (if str "currency" = "CNY" then CNY else USD);
        base =
          rates_of_json
            (Option.value (Json.find "base" json) ~default:Json.Null);
        tier =
          (match Json.find "tier" json with
           | Some (Json.Array [ threshold; rates ]) -> (
               match Json.as_float threshold with
               | Some threshold ->
                   Some (threshold, rates_of_json rates)
               | None -> None)
           | _ -> None);
        source =
          (if str "source" = "openrouter" then Openrouter
           else Manual);
      };
  }

(* Cache by payload identity: aggregation memos key on the
   store list identity, so an unchanged book must return
   the same list object. Refresh at most every 2s; a host
   outage keeps the last book instead of zeroing costs. *)
let cache : (float * string * store) ref = ref (0., "", [])
let cache_lock = Mutex.create ()

let load_cached () =
  let now = Unix.gettimeofday () in
  Mutex.lock cache_lock;
  let at, payload, store = !cache in
  if now -. at < 2. then begin
    Mutex.unlock cache_lock;
    store
  end
  else begin
    Mutex.unlock cache_lock;
    match Web_host.query_json "/__plugin-web/token-prices" with
    | None -> store
    | Some json ->
        let fresh_payload = Json.to_string json in
        if fresh_payload = payload then begin
          Mutex.lock cache_lock;
          cache := (now, payload, store);
          Mutex.unlock cache_lock;
          store
        end
        else
          let fresh =
            match Json.find "entries" json with
            | Some (Json.Array items) -> List.map entry_of_json items
            | _ -> []
          in
          Mutex.lock cache_lock;
          cache := (now, fresh_payload, fresh);
          Mutex.unlock cache_lock;
          fresh
  end

let normalize_cache : (string, string) Hashtbl.t = Hashtbl.create 64
let normalize_lock = Mutex.create ()

let normalize_model_name name =
  Mutex.lock normalize_lock;
  let cached = Hashtbl.find_opt normalize_cache name in
  Mutex.unlock normalize_lock;
  match cached with
  | Some normalized -> normalized
  | None ->
      let normalized =
        match
          Web_host.dispatch ~method_:"POST"
            ~path:"/__plugin-web/normalize" ~query:[]
            ~body:
              (Json.to_string
                 (Json.Object
                    [
                      ( "names",
                        Json.Array [ Json.String name ] );
                    ]))
        with
        | Some (200, json) -> (
            match Json.find "normalized" json with
            | Some (Json.Array [ Json.String value ]) -> value
            | _ -> String.lowercase_ascii name)
        | _ -> String.lowercase_ascii name
      in
      Mutex.lock normalize_lock;
      Hashtbl.replace normalize_cache name normalized;
      Mutex.unlock normalize_lock;
      normalized

let model_suffix key =
  match String.rindex_opt key '/' with
  | Some i -> String.sub key (i + 1) (String.length key - i - 1)
  | None -> key

let find_for_model store key =
  match List.find_opt (fun entry -> entry.key = key) store with
  | Some entry -> Some entry.entry_price
  | None ->
      let wanted_suffix =
        normalize_model_name (model_suffix key)
      in
      let wanted_full = normalize_model_name key in
      let matches =
        List.filter
          (fun entry ->
            entry.normalized_suffix = wanted_suffix
            || entry.normalized = wanted_full)
          store
      in
      (match
         List.find_opt
           (fun entry -> entry.entry_price.source = Manual)
           matches
       with
       | Some entry -> Some entry.entry_price
       | None -> (
           match matches with
           | entry :: _ -> Some entry.entry_price
           | [] -> None))

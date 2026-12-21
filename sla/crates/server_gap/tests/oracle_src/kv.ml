(* Face for Kv: a scripted in-memory store mirroring lib/kv.ml
   over stored JSON text, as the real service does (set stores
   Json.to_string value in the kv table; get/scan parse it
   back, so invalid JSON is a miss and Json.parse field dedup
   applies). set upserts by key, remove deletes by key,
   scan_all returns prefix matches in key order with values
   parsed (unparseable rows skipped, as in the real scan).
   Every call is logged as one canonical line, mirrored in
   SLA. *)

type entry = { key : string; value : Json.t }

let store : (string * string) list ref = ref []
let log : string list ref = ref []

let has_prefix s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let parse_opt text =
  match Json.parse text with Ok value -> Some value | Error _ -> None

let get _db key =
  log := !log @ [ "get " ^ key ];
  match List.find_opt (fun (k, _) -> k = key) !store with
  | Some (_, text) -> parse_opt text
  | None -> None

let set _db key value =
  let text = Json.to_string value in
  log := !log @ [ "set " ^ key ^ " " ^ text ];
  if List.exists (fun (k, _) -> k = key) !store then
    store :=
      List.map (fun (k, t) -> if k = key then (k, text) else (k, t)) !store
  else store := !store @ [ (key, text) ]

let remove _db key =
  log := !log @ [ "remove " ^ key ];
  store := List.filter (fun (k, _) -> k <> key) !store

let scan_all _db prefix =
  log := !log @ [ "scan " ^ prefix ];
  List.sort
    (fun a b -> String.compare a.key b.key)
    (List.filter_map
       (fun (key, text) ->
         if has_prefix key prefix then
           match parse_opt text with
           | Some value -> Some { key; value }
           | None -> None
         else None)
       !store)

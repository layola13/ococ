(* Oracle face for Credential: verbatim types/store logic from lib/credential.ml,
   with a deterministic per-store create_id (SLA algorithm). *)

type metadata = (string * Json.t) list

type value =
  | Key of { key : string; metadata : metadata option }
  | OAuth of {
      method_id : string;
      refresh : string;
      access : string;
      expires : int;
      metadata : metadata option;
    }
  | External of { method_id : string; metadata : metadata option }

type entry = {
  id : string;
  integration_id : string;
  label : string;
  active : bool;
  value : value;
}

(* Credential.Info in core/src/credential.ts: Entry without [active]. *)
type info = {
  info_id : string;
  info_integration_id : string;
  info_label : string;
  info_value : value;
}

let info_of_entry entry =
  {
    info_id = entry.id;
    info_integration_id = entry.integration_id;
    info_label = entry.label;
    info_value = entry.value;
  }

(* Credential.ID.create: "cred_" ^ ascending() *)
let method_name = function
  | Key _ -> "key"
  | OAuth _ -> "oauth"
  | External _ -> "external"

(* core/src/credential.ts expiring: expires 0 means no lifetime,
   default margin five minutes. *)
let expiring ?(margin_ms = 5 * 60 * 1000) ~now_ms = function
  | OAuth { expires; _ } -> expires <> 0 && expires <= now_ms + margin_ms
  | Key _ | External _ -> false


type stored = { entry : entry; seq : int }

(* Credential.Event.Switched subscribers (bus, global): a create
   that activates, an activate that changes the selection, and a
   remove of the selected credential publish the integration whose
   account changed, with the new credential id (None when none is
   left). *)
type switched_subscriber = integration_id:string -> string option -> unit

type store = {
  mutable rows : stored list;
  mutable next_seq : int;
  mutable switched_subscribers : switched_subscriber list;
  mutable id_counter : int;
}

let create_store () =
  { rows = []; next_seq = 0; switched_subscribers = []; id_counter = 0 }

(* Deterministic id (SLA algorithm): per-store counter incremented
   before use; 12 hex-ish nibbles of counter * 2654435761 (64-bit),
   then 14 LCG picks. *)
let create_id store =
  store.id_counter <- store.id_counter + 1;
  let counter = store.id_counter in
  let chars = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz" in
  let buf = Buffer.create 26 in
  let x = Int64.mul (Int64.of_int counter) 2654435761L in
  for i = 11 downto 0 do
    let nib =
      Int64.to_int
        (Int64.logand (Int64.shift_right_logical x (i * 4)) 15L)
    in
    Buffer.add_char buf chars.[nib]
  done;
  let s =
    ref
      (Int64.add
         (Int64.mul (Int64.of_int counter) 6364136223846793005L)
         1442695040888963407L)
  in
  for _ = 1 to 14 do
    s :=
      Int64.add (Int64.mul !s 6364136223846793005L) 1442695040888963407L;
    let pick =
      Int64.to_int (Int64.rem (Int64.shift_right_logical !s 33) 62L)
    in
    Buffer.add_char buf chars.[pick]
  done;
  "cred_" ^ Buffer.contents buf

let subscribe_switched store subscriber =
  store.switched_subscribers <- store.switched_subscribers @ [ subscriber ]

let publish_switched store ~integration_id credential_id =
  List.iter
    (fun subscriber ->
      try subscriber ~integration_id credential_id with _ -> ())
    store.switched_subscribers

(* rows(): order by active asc, time_created asc, id asc. *)
let sorted rows =
  List.sort
    (fun a b ->
      match (a.entry.active, b.entry.active) with
      | false, true -> -1
      | true, false -> 1
      | _ ->
          if a.seq <> b.seq then compare a.seq b.seq
          else String.compare a.entry.id b.entry.id)
    rows

let all store = List.map (fun row -> row.entry) (sorted store.rows)

let list store integration_id =
  all store |> List.filter (fun entry -> entry.integration_id = integration_id)

let get store id =
  List.find_opt (fun row -> row.entry.id = id) store.rows
  |> Option.map (fun row -> row.entry)

let active_entry store integration_id =
  let candidates =
    List.filter (fun row -> row.entry.integration_id = integration_id) store.rows
  in
  (* currentActive: active desc, time_created desc, id desc. *)
  match
    List.sort
      (fun a b ->
        match (a.entry.active, b.entry.active) with
        | true, false -> -1
        | false, true -> 1
        | _ ->
            if a.seq <> b.seq then compare b.seq a.seq
            else String.compare b.entry.id a.entry.id)
      candidates
  with
  | row :: _ -> Some row.entry
  | [] -> None

let set_active store integration_id active_id =
  store.rows <-
    List.map
      (fun row ->
        if row.entry.integration_id = integration_id then
          { row with entry = { row.entry with active = row.entry.id = active_id } }
        else row)
      store.rows

(* integration.ts createCredential label choice: the integration
   name, then "<name> 2", "<name> 3", ... avoiding existing labels
   for that integration. *)
let unique_label store ~integration_id base =
  let taken =
    List.filter_map
      (fun row ->
        if row.entry.integration_id = integration_id then
          Some row.entry.label
        else None)
      store.rows
  in
  if not (List.mem base taken) then base
  else
    let rec next n =
      let candidate = Printf.sprintf "%s %d" base n in
      if List.mem candidate taken then next (n + 1) else candidate
    in
    next 2

(* create: label defaults to "default". The new credential becomes the
   selection unless activate is false and the integration already has
   a credential. *)
let create store ?id ?label ?activate ~integration_id value =
  let id = (match id with Some id -> id | None -> create_id store) in
  if Option.is_some (get store id) then
    invalid_arg ("credential already exists: " ^ id);
  let current = active_entry store integration_id in
  let activate =
    match activate with Some false -> Option.is_none current | _ -> true
  in
  let entry =
    {
      id;
      integration_id;
      label = Option.value label ~default:"default";
      active = activate;
      value;
    }
  in
  if activate then set_active store integration_id id;
  store.rows <- store.rows @ [ { entry; seq = store.next_seq } ];
  store.next_seq <- store.next_seq + 1;
  if activate then publish_switched store ~integration_id (Some id);
  entry

let activate store id =
  match get store id with
  | None -> false
  | Some entry ->
      (match active_entry store entry.integration_id with
       | Some current when current.id = id -> ()
       | _ ->
           set_active store entry.integration_id id;
           publish_switched store ~integration_id:entry.integration_id
             (Some id));
      true

let update store id ?label ?value () =
  match get store id with
  | None -> false
  | Some _ ->
      store.rows <-
        List.map
          (fun row ->
            if row.entry.id = id then
              {
                row with
                entry =
                  {
                    row.entry with
                    label = Option.value label ~default:row.entry.label;
                    value = Option.value value ~default:row.entry.value;
                  };
              }
            else row)
          store.rows;
      true

(* remove: deleting the selected credential selects the newest
   remaining one for the integration. *)
let remove store id =
  match get store id with
  | None -> false
  | Some entry ->
      let was_active =
        match active_entry store entry.integration_id with
        | Some current -> current.id = id
        | None -> false
      in
      store.rows <- List.filter (fun row -> row.entry.id <> id) store.rows;
      (if was_active then
         let replacement =
           match
             List.filter
               (fun row -> row.entry.integration_id = entry.integration_id)
               store.rows
             |> List.sort (fun a b ->
                    if a.seq <> b.seq then compare b.seq a.seq
                    else String.compare b.entry.id a.entry.id)
           with
           | replacement :: _ ->
               set_active store entry.integration_id replacement.entry.id;
               Some replacement.entry.id
           | [] -> None
         in
         publish_switched store ~integration_id:entry.integration_id
           replacement);
      true

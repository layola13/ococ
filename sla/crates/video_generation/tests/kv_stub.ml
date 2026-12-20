(* Kv stub face for the video_generation differential: the
   observable semantics of lib/kv.ml over the stub store's kv
   table (invalid JSON is a miss, prefix scans in key order
   dropping invalid rows, Leader_lease conditional claim with
   json_extract NULL semantics), with every call logged in
   the same form the SLA port logs. *)

type entry = { key : string; value : Json.t }

let get db ?on_invalid key =
  let raw = Hashtbl.find_opt db.Sqlite_store.kv key in
  Sqlite_store.log_line db
    ("kv_get " ^ key ^ " -> " ^ Option.value raw ~default:"-");
  match raw with
  | Some raw -> (
      match Json.parse raw with
      | Ok value -> Some value
      | Error _ -> on_invalid)
  | None -> None

let set db key value =
  let raw = Json.to_string value in
  Sqlite_store.log_line db ("kv_set " ^ key ^ " " ^ raw);
  Hashtbl.replace db.Sqlite_store.kv key raw

let remove db key =
  Sqlite_store.log_line db ("kv_remove " ^ key);
  Hashtbl.remove db.Sqlite_store.kv key

let scan_all db ?limit prefix =
  let limit =
    match limit with
    | Some f when Float.is_nan f -> 100
    | Some f -> min (max (int_of_float (Float.floor f)) 1) 1000
    | None -> 100
  in
  let keys =
    Hashtbl.fold
      (fun key _ acc ->
        if
          String.length key >= String.length prefix
          && String.sub key 0 (String.length prefix) = prefix
        then key :: acc
        else acc)
      db.Sqlite_store.kv []
    |> List.sort String.compare
  in
  let entries =
    List.filter_map
      (fun key ->
        match Json.parse (Hashtbl.find db.Sqlite_store.kv key) with
        | Ok value -> Some { key; value }
        | Error _ -> None)
      keys
  in
  Sqlite_store.log_line db
    ("kv_scan_all " ^ prefix ^ " limit=" ^ string_of_int limit ^ " -> "
    ^ String.concat "," (List.map (fun e -> e.key) entries));
  entries

module Leader_lease = struct
  type t = { db : Sqlite_store.t; key : string; owner : string; ttl : int }

  let make db ~key ~owner ~ttl = { db; key; owner; ttl }

  let claim lease now =
    let raw =
      Json.to_string
        (Json.Object
           [
             ("owner", Json.String lease.owner);
             ("until", Json.Number (string_of_int (now + lease.ttl)));
           ])
    in
    let claimed =
      match Hashtbl.find_opt lease.db.Sqlite_store.kv lease.key with
      | None ->
          Hashtbl.replace lease.db.Sqlite_store.kv lease.key raw;
          true
      | Some existing_raw -> (
          match Json.parse existing_raw with
          | Error _ -> false
          | Ok existing ->
              let owner_match =
                match Json.find "owner" existing with
                | Some (Json.String s) -> s = lease.owner
                | _ -> false
              in
              let until_ok =
                match Json.find "until" existing with
                | Some (Json.Number _ as v) -> (
                    match Json.as_float v with
                    | Some f -> f <= float_of_int now
                    | None -> false)
                | Some (Json.Bool b) -> (if b then 1 else 0) <= now
                | _ -> false
              in
              if owner_match || until_ok then begin
                Hashtbl.replace lease.db.Sqlite_store.kv lease.key raw;
                true
              end
              else false)
    in
    Sqlite_store.log_line lease.db
      ("lease_claim " ^ lease.key ^ " owner=" ^ lease.owner ^ " ttl="
      ^ string_of_int lease.ttl ^ " now=" ^ string_of_int now ^ " -> "
      ^ if claimed then "1" else "0");
    claimed
end

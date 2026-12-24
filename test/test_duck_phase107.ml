(* Phase 107: Kv service + Leader_lease caller rewiring to
   the classified twins (phases 87/95).

   The twins existed but lib/kv.ml still called the plain
   swallowing forms: on a corrupt kv segment [kv_get] reads
   as a miss, so Leader_lease.claim treated an unreadable
   lease row as "no lease" and stole it (kv_set then
   blind-inserted a duplicate key row and persisted it),
   and Kv.set/set_many/remove/remove_many reported success
   while compounding the corruption.  This phase rewires
   every duck call in lib/kv.ml to the classified twin:
   reads keep their option/list shapes but log the failure
   to stderr instead of silently missing, writes keep the
   dropped-with-stderr-note shape with the verbatim
   message, and a lease claim on an unreadable row refuses
   (false) instead of stealing.  Sqlite path unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase107.exe
     _build/default/test/test_duck_phase107.exe *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let die = function Ok v -> v | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let find_sub data needle =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go 0

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let lease_value owner until =
  Printf.sprintf "{\"owner\":%S,\"until\":%d}" owner until

(* seed a duck file beside [store_path]: 200 kv rows plus a
   live lease row owned by owner-a *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.kv_init db);
  for i = 1 to 200 do
    die
      (Duck_db.kv_set db ~now_ms:(Int64.of_int (1000 + i))
         (Printf.sprintf "kvkey%05d" i)
         (Printf.sprintf "\"kvval%05d\"" i))
  done;
  die
    (Duck_db.kv_set db ~now_ms:2000L "lease:leader"
       (lease_value "owner-a" 2_000_000_000));
  die (Duck_db.create_index db "kv" "key");
  die (Duck_db.save db duck_path);
  duck_path

let () =
  let dir = temp_dir "duck_phase107" in
  let at name = Filename.concat dir name in
  Duck_backend.set_backend (Some Duck_backend.Duck);

  (* ---- clean duck: service + lease semantics unchanged ---- *)
  let clean_path = at "clean.db" in
  ignore (seed_duck clean_path);
  let store = open_store clean_path in
  check "clean Kv.get seeded row"
    (Kv.get store "kvkey00042" = Some (Json.String "kvval00042"));
  Kv.set store "kvkey00042" (Json.String "newval");
  check "clean Kv.set/get roundtrip"
    (Kv.get store "kvkey00042" = Some (Json.String "newval"));
  Kv.set_many store
    [ ("batch:a", Json.String "1"); ("batch:b", Json.String "2") ];
  Kv.remove store "batch:a";
  Kv.remove_many store [ "batch:b"; "batch:missing" ];
  check "clean Kv.set_many/remove/remove_many"
    (Kv.get store "batch:a" = None && Kv.get store "batch:b" = None);
  check "clean Kv.scan prefix"
    (let r = Kv.scan store ~prefix:"kvkey0004" () in
     List.length r.entries = 10);
  let lease_b =
    Kv.Leader_lease.make store ~key:"lease:leader" ~owner:"owner-b"
      ~ttl:60
  in
  let lease_a =
    Kv.Leader_lease.make store ~key:"lease:leader" ~owner:"owner-a"
      ~ttl:60
  in
  check "clean lease: other owner cannot claim live lease"
    (Kv.Leader_lease.claim lease_b 1_000_000 = false);
  check "clean lease: same owner reclaims"
    (Kv.Leader_lease.claim lease_a 1_000_000 = true);
  check "clean lease: expired lease claimable by other"
    (Kv.Leader_lease.claim lease_b 1_000_061 = true);
  Kv.Leader_lease.release lease_b;
  check "clean lease: released lease claimable"
    (Kv.Leader_lease.claim lease_a 1_000_100 = true);

  (* ---- corrupt lease row: refuse, never steal ----
     DUCKDB7 checksums are per 256B sub-block, so flipping
     a byte in the lease value corrupts only its sub-block:
     the lease row reads as a miss while neighbouring rows
     stay readable -- exactly the steal shape. *)
  let lease_path = at "corrupt_lease.db" in
  let lease_duck = seed_duck lease_path in
  let lease_data = read_file lease_duck in
  let lease_corrupt =
    match find_sub lease_data "owner-a" with
    | Some pos -> flip lease_data (pos + String.length "owner-a" - 1)
    | None -> failwith "fixture marker not found"
  in
  write_file lease_duck lease_corrupt;
  let store = open_store lease_path in
  let lease_b =
    Kv.Leader_lease.make store ~key:"lease:leader" ~owner:"owner-b"
      ~ttl:60
  in
  check "corrupt lease: claim refuses instead of stealing"
    (Kv.Leader_lease.claim lease_b 1_000_000 = false);
  check "corrupt lease: claim wrote nothing"
    (read_file lease_duck = lease_corrupt);
  let lease_a =
    Kv.Leader_lease.make store ~key:"lease:leader" ~owner:"owner-a"
      ~ttl:60
  in
  Kv.Leader_lease.release lease_a;
  check "corrupt lease: release is a no-op, file untouched"
    (read_file lease_duck = lease_corrupt);

  (* ---- corrupt kv row: writes refuse, never duplicate ---- *)
  let corrupt_path = at "corrupt.db" in
  let duck_path = seed_duck corrupt_path in
  let clean_data = read_file duck_path in
  let corrupt_data =
    match find_sub clean_data "kvval00042" with
    | Some pos ->
        flip clean_data (pos + String.length "kvval00042" - 1)
    | None -> failwith "fixture marker not found"
  in
  write_file duck_path corrupt_data;
  let store = open_store corrupt_path in
  check "corrupt Kv.get misses (shape kept)"
    (Kv.get store "kvkey00042" = None);
  check "corrupt Kv.scan empty (shape kept)"
    ((Kv.scan store ~prefix:"kvkey" ()).entries = []);
  Kv.set store "kvkey00042" (Json.String "dup");
  check "corrupt Kv.set dropped, file untouched"
    (read_file duck_path = corrupt_data);
  Kv.set_many store [ ("kvkey00043", Json.String "dup") ];
  check "corrupt Kv.set_many dropped, file untouched"
    (read_file duck_path = corrupt_data);
  Kv.remove store "kvkey00042";
  Kv.remove_many store [ "kvkey00043" ];
  check "corrupt Kv.remove/remove_many dropped, file untouched"
    (read_file duck_path = corrupt_data);
  check "corrupt file still classified corrupt on direct load"
    (match Duck_db.load duck_path with
     | Ok db -> (
         match Duck_db.kv_rows_classified db with
         | Error e -> e.Duck_db.kind = Duck_db.Corrupt_file
         | Ok _ -> false)
     | Error _ -> false);

  (* ---- explicit sqlite: lease semantics unchanged ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let sqlite_store = open_store (at "sqlite.db") in
  let lease_a =
    Kv.Leader_lease.make sqlite_store ~key:"lease:leader"
      ~owner:"owner-a" ~ttl:60
  in
  let lease_b =
    Kv.Leader_lease.make sqlite_store ~key:"lease:leader"
      ~owner:"owner-b" ~ttl:60
  in
  check "sqlite lease: fresh claim, other refused, release, reclaim"
    (Kv.Leader_lease.claim lease_a 1_000_000 = true
    && Kv.Leader_lease.claim lease_b 1_000_000 = false);
  Kv.Leader_lease.release lease_a;
  check "sqlite lease: claimable after release"
    (Kv.Leader_lease.claim lease_b 1_000_000 = true);
  Kv.set sqlite_store "k" (Json.String "v");
  check "sqlite Kv.set/get unchanged"
    (Kv.get sqlite_store "k" = Some (Json.String "v"));

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

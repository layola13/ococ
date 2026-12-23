(* Phase 50: explicit kv batch remove.  [Duck_db.kv_delete_many]
   / [Kv.remove_many] persist a caller-held stale-key list
   with one save (one fsync) instead of one per key, with
   sequential-[remove] semantics; the per-call path and its
   durability acknowledgement are unchanged.  Synthetic data
   only, isolated temp dirs. *)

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

let seed db n =
  die
    (Duck_db.kv_set_many db ~now_ms:1000L
       (List.init n (fun i ->
            ("k" ^ string_of_int i, "v" ^ string_of_int i))))

let () =
  let dir = temp_dir "duck_phase50" in
  (* batch delete, one save, reopen *)
  let p1 = Filename.concat dir "batch.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.kv_init db);
  seed db 200;
  die (Duck_db.save db p1);
  let removed =
    die
      (Duck_db.kv_delete_many db
         (List.init 150 (fun i -> "k" ^ string_of_int i)))
  in
  die (Duck_db.save db p1);
  let db' = die (Duck_db.open_file p1) in
  check "batch delete 150 durable after reopen"
    (removed = 150 && Duck_db.kv_get db' "k0" = None
     && Duck_db.kv_get db' "k149" = None
     && Duck_db.kv_get db' "k150" = Some "v150"
     && List.length (Duck_db.kv_rows db') = 50);
  (* equivalence with sequential kv_delete: same rows/order,
     missing keys no-op, duplicates delete once *)
  let keys = [ "a"; "missing"; "b"; "a"; "also-missing" ] in
  let mk () =
    let d = Duck_db.open_db () in
    die (Duck_db.kv_init d);
    die
      (Duck_db.kv_set_many d ~now_ms:42L
         [ ("a", "1"); ("b", "2"); ("c", "3") ]);
    d
  in
  let seq = mk () in
  let seq_removed =
    List.fold_left
      (fun acc k -> acc + die (Duck_db.kv_delete seq k))
      0 keys
  in
  let bat = mk () in
  let bat_removed = die (Duck_db.kv_delete_many bat keys) in
  check "batch equals sequential kv_delete rows"
    (Duck_db.kv_rows bat = Duck_db.kv_rows seq
     && bat_removed = seq_removed && bat_removed = 2
     && Duck_db.kv_get bat "c" = Some "3");
  (* empty batch: Ok 0, touches nothing, even without kv *)
  let before = Duck_db.kv_rows bat in
  check "empty batch no-op"
    (Duck_db.kv_delete_many bat [] = Ok 0
     && Duck_db.kv_rows bat = before);
  let bare = Duck_db.open_db () in
  check "empty batch on missing kv table ok"
    (Duck_db.kv_delete_many bare [] = Ok 0);
  check "non-empty batch on missing kv table errors"
    (match Duck_db.kv_delete_many bare [ "x" ] with
     | Error _ -> true
     | Ok _ -> false);
  (* single-key batch behaves as kv_delete *)
  check "single-key batch"
    (die (Duck_db.kv_delete_many bat [ "c" ]) = 1
     && Duck_db.kv_get bat "c" = None
     && die (Duck_db.kv_delete_many bat [ "c" ]) = 0);
  (* Kv.remove_many end to end, duck backend *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store =
    match
      Sqlite_store.open_store (Filename.concat dir "opencode.db")
    with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  Kv.set_many store
    (List.init 50 (fun i ->
         ("p50:" ^ string_of_int i, Json.String ("v" ^ string_of_int i))));
  Kv.remove_many store
    (List.init 40 (fun i -> "p50:" ^ string_of_int i)
     @ [ "p50:missing"; "p50:0" ]);
  Kv.remove_many store [];
  check "Kv.remove_many duck get"
    (Kv.get store "p50:0" = None && Kv.get store "p50:39" = None
     && Kv.get store "p50:40" = Some (Json.String "v40")
     && Kv.get store "p50:49" = Some (Json.String "v49"));
  (* Kv.remove_many end to end, explicit sqlite backend *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let store2 =
    match
      Sqlite_store.open_store (Filename.concat dir "sqlite.db")
    with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  Kv.set_many store2
    [ ("a", Json.String "1"); ("b", Json.Number "2");
      ("c", Json.String "3") ];
  Kv.remove_many store2 [ "a"; "missing"; "a" ];
  Kv.remove_many store2 [];
  check "Kv.remove_many sqlite get"
    (Kv.get store2 "a" = None
     && Kv.get store2 "b" = Some (Json.Number "2")
     && Kv.get store2 "c" = Some (Json.String "3"));
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Phase 49: explicit kv batch set.  [Duck_db.kv_set_many] /
   [Kv.set_many] persist a caller-held batch with one save
   (one fsync) instead of one per key, with sequential-[set]
   semantics and all-or-nothing failure; the per-call path
   and its durability acknowledgement are unchanged.
   Synthetic data only, isolated temp dirs. *)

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

let () =
  let dir = temp_dir "duck_phase49" in
  (* batch of new keys, one save, reopen *)
  let p1 = Filename.concat dir "batch.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.kv_init db);
  die (Duck_db.save db p1);
  let pairs =
    List.init 200 (fun i ->
        ("k" ^ string_of_int i, "v" ^ string_of_int i))
  in
  die (Duck_db.kv_set_many db ~now_ms:1000L pairs);
  die (Duck_db.save db p1);
  let db' = die (Duck_db.open_file p1) in
  check "batch 200 keys durable after reopen"
    (Duck_db.kv_get db' "k0" = Some "v0"
     && Duck_db.kv_get db' "k199" = Some "v199"
     && List.length (Duck_db.kv_rows db') = 200);
  (* equivalence with sequential kv_set: same rows, same order,
     same timestamps, including replace and duplicate keys *)
  let ops =
    [ ("a", "1"); ("b", "2"); ("a", "3"); ("c", "4"); ("b", "5") ]
  in
  let seq = Duck_db.open_db () in
  die (Duck_db.kv_init seq);
  List.iter
    (fun (k, v) -> die (Duck_db.kv_set seq ~now_ms:42L k v))
    ops;
  let bat = Duck_db.open_db () in
  die (Duck_db.kv_init bat);
  die (Duck_db.kv_set_many bat ~now_ms:42L ops);
  check "batch equals sequential kv_set rows"
    (Duck_db.kv_rows bat = Duck_db.kv_rows seq);
  check "duplicate keys last-wins, single row"
    (Duck_db.kv_get bat "a" = Some "3"
     && Duck_db.kv_get bat "b" = Some "5"
     && List.length (Duck_db.kv_rows bat) = 3);
  (* replace existing + add new in one batch *)
  die
    (Duck_db.kv_set_many bat ~now_ms:43L
       [ ("a", "9"); ("d", "10") ]);
  check "batch replace + insert"
    (Duck_db.kv_get bat "a" = Some "9"
     && Duck_db.kv_get bat "d" = Some "10"
     && List.length (Duck_db.kv_rows bat) = 4);
  (* all-or-nothing: one over-bound cell rejects the whole
     batch, earlier pairs and old values untouched *)
  let huge = String.make (16 * 1024 * 1024 + 1) 'x' in
  let before = Duck_db.kv_rows bat in
  check "over-bound cell rejects whole batch"
    (match
       Duck_db.kv_set_many bat ~now_ms:44L
         [ ("e", "11"); ("a", huge); ("f", "12") ]
     with
     | Error _ -> Duck_db.kv_rows bat = before
     | Ok () -> false);
  (* empty batch: Ok, touches nothing, even without kv table *)
  check "empty batch no-op"
    (Duck_db.kv_set_many bat ~now_ms:45L [] = Ok ()
     && Duck_db.kv_rows bat = before);
  let bare = Duck_db.open_db () in
  check "empty batch on missing kv table ok"
    (Duck_db.kv_set_many bare ~now_ms:45L [] = Ok ());
  check "non-empty batch on missing kv table errors"
    (match Duck_db.kv_set_many bare ~now_ms:45L [ ("x", "y") ] with
     | Error _ -> true
     | Ok () -> false);
  (* single-pair batch behaves as kv_set *)
  die (Duck_db.kv_set_many bat ~now_ms:46L [ ("g", "13") ]);
  check "single-pair batch" (Duck_db.kv_get bat "g" = Some "13");
  (* Kv.set_many end to end, duck backend *)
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
         ("p49:" ^ string_of_int i, Json.String ("v" ^ string_of_int i))));
  Kv.set_many store
    [ ("p49:0", Json.String "new"); ("p49:dup", Json.String "1");
      ("p49:dup", Json.String "2") ];
  Kv.set_many store [];
  check "Kv.set_many duck get"
    (Kv.get store "p49:0" = Some (Json.String "new")
     && Kv.get store "p49:49" = Some (Json.String "v49")
     && Kv.get store "p49:dup" = Some (Json.String "2"));
  (* Kv.set_many end to end, explicit sqlite backend *)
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
      ("a", Json.String "3") ];
  Kv.set_many store2 [];
  check "Kv.set_many sqlite get, dup last-wins"
    (Kv.get store2 "a" = Some (Json.String "3")
     && Kv.get store2 "b" = Some (Json.Number "2"));
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

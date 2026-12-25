(* Phase 170: delete sqlite fallback, first cut.
   User direction: no fallback, full replacement, users
   must not need sqlite installed.  This phase removes
   the two already-dispatched bypass else branches
   (Mcp_resilience.prune, Video_generation.finish) so
   they always run on duck, and drops the optional
   sqlite3 entry from Deps (first-run prompt no longer
   offers to install it).  Explicit --db sqlite stays
   for the rest of the store this phase; the stock
   import reader stays.  Synthetic data only.

     dune build -j 2 test/test_duck_phase170.exe
     _build/default/test/test_duck_phase170.exe *)

open Ocaml_opencode_lib

module VG = Video_generation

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

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let duck_kv_get duck_path key =
  match Duck_db.load duck_path with
  | Ok db -> (
      match Duck_db.kv_get_classified db key with
      | Ok v -> v
      | Error e -> failwith e.Duck_db.message)
  | Error e -> failwith e

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  go 0

let now = 1700000000000

let running : VG.record =
  VG.Running
    {
      remote = "remote-1";
      session_id = None;
      name = Some "cat.mp4";
      model = Json.Object [ ("id", Json.String "m1") ];
      location = Json.Object [];
      created = now;
    }

let () =
  let dir = temp_dir "duck_phase170" in
  let at name = Filename.concat dir name in

  (* ---- deps: sqlite3 no longer an optional dep ---- *)
  check "optional deps carry no sqlite3"
    (not
       (List.exists
          (fun (d : Deps.dep) -> d.name = "sqlite3")
          Deps.optional_deps));
  check "required deps still empty" (Deps.required_deps = []);
  let missing_names =
    Deps.missing ~path:(Some dir) (Deps.required_deps @ Deps.optional_deps)
    |> List.map (fun (d : Deps.dep) -> d.name)
  in
  check "missing list never names sqlite3"
    (not (List.mem "sqlite3" missing_names));
  check "install hint for missing never names sqlite3"
    (not (contains (Deps.install_hint ~path:(Some dir) missing_names) "sqlite"));

  (* ---- prune under explicit sqlite backend: duck only ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let path = at "prune.db" in
  let duck_path = path ^ ".duck" in
  let seed = Duck_db.open_db () in
  die (Duck_db.kv_init seed);
  let now_ms = Sqlite_store.now_ms () in
  let old =
    Int64.sub now_ms
      (Int64.of_int (Mcp_resilience.saved_ttl_ms + 60_000))
  in
  die
    (Duck_db.kv_set seed ~now_ms:old "mcp/tools/expired"
       "{\"updated\":1,\"tools\":[]}");
  die
    (Duck_db.kv_set seed ~now_ms "mcp/tools/fresh"
       (Printf.sprintf "{\"updated\":%Ld,\"tools\":[]}" now_ms));
  die (Duck_db.save seed duck_path);
  let store = open_store path in
  Kv.set store "mcp/tools/sqlite-row"
    (Json.Object [ ("updated", Json.Number "1") ]);
  ignore
    (Sqlite_store.exec store
       ("UPDATE kv SET time_updated = " ^ Int64.to_string old
        ^ " WHERE key = 'mcp/tools/sqlite-row';"));
  Mcp_resilience.prune store;
  check "sqlite backend: prune drops expired duck listing"
    (duck_kv_get duck_path "mcp/tools/expired" = None);
  check "sqlite backend: prune keeps fresh duck listing"
    (duck_kv_get duck_path "mcp/tools/fresh" <> None);
  check "sqlite backend: prune leaves sqlite kv untouched"
    (Kv.get store "mcp/tools/sqlite-row" <> None);
  Sqlite_store.close store;

  (* ---- finish under explicit sqlite backend: duck only ---- *)
  let blob_dir = at "blobs" in
  Unix.mkdir blob_dir 0o700;
  let path = at "video.db" in
  let duck_path = path ^ ".duck" in
  let seed = Duck_db.open_db () in
  die (Duck_db.kv_init seed);
  die
    (Duck_db.kv_set seed ~now_ms:1L "video:job170"
       (Json.to_string (VG.encode running)));
  die (Duck_db.save seed duck_path);
  let store = open_store path in
  Kv.set store "video:job170" (VG.encode running);
  let service = VG.make_service ~db:store ~blob_dir in
  let blob =
    match VG.write_blob service ~mime:"video/mp4" "video-bytes-170" with
    | Ok id -> id
    | Error e -> failwith e
  in
  check "sqlite backend: finish lands on duck record"
    (VG.finish service "job170" running (VG.Completed_outcome [ blob ]) now);
  check "sqlite backend: duck record completed, blob kept"
    (match duck_kv_get duck_path "video:job170" with
     | Some raw -> contains raw "\"completed\""
     | None -> false);
  check "sqlite backend: finish leaves sqlite kv row running"
    (match Kv.get store "video:job170" with
     | Some json -> contains (Json.to_string json) "\"running\""
     | None -> false);
  let blob2 =
    match VG.write_blob service ~mime:"video/mp4" "video-bytes-170b" with
    | Ok id -> id
    | Error e -> failwith e
  in
  check "sqlite backend: repeat finish refused, blobs cleaned"
    (not
       (VG.finish service "job170" running
          (VG.Completed_outcome [ blob2 ]) now)
     && VG.blob_bytes service blob2 = None);
  Sqlite_store.close store;

  (* ---- duck default still works for both ---- *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store (at "duck.db") in
  Kv.set store "mcp/tools/expired"
    (Json.Object [ ("updated", Json.Number "1") ]);
  ignore
    (Duck_backend.with_duck "kv" store.Sqlite_store.path
       store.Sqlite_store.duck_token (fun state ->
         match
           Duck_db.kv_set state.duck
             ~now_ms:
               (Int64.sub (Sqlite_store.now_ms ())
                  (Int64.of_int (Mcp_resilience.saved_ttl_ms + 60_000)))
             "mcp/tools/expired" "{\"updated\":1,\"tools\":[]}"
         with
         | Ok () -> Duck_backend.persist "kv" state
         | Error e -> failwith e));
  Mcp_resilience.prune store;
  check "duck backend: prune still drops expired"
    (Kv.get store "mcp/tools/expired" = None);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

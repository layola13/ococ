(* Phase 132: mcp_resilience prune caller rewiring to the
   classified twins.

   Phase 131's honest bound named the last plain-face
   caller with a real OCaml call site: Mcp_resilience.prune
   (called once per MCP pool from mcp_wiring) read the kv
   table through plain Duck_db.kv_rows and deleted through
   plain Duck_db.kv_delete with the result ignored.  On a
   corrupt kv segment kv_rows answered [] so prune
   silently pruned nothing -- expired saved tool listings
   accumulated forever with no stderr trace -- and a
   failing delete was ignored while persist still ran.
   The other plain-face wiring points (event/job/
   account_state/project_directory/workspace/
   session_asset/session_part/account stores) have no
   OCaml callers, only tests.  This phase reads through
   kv_rows_classified and deletes through
   kv_delete_many_classified: storage failure is a stderr
   line and zero writes, clean and sqlite semantics
   unchanged.  Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase132.exe
     _build/default/test/test_duck_phase132.exe *)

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

let contains data needle = find_sub data needle <> None

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let capture_stderr dir f =
  let path = Filename.concat dir "stderr.txt" in
  let fd =
    Unix.openfile path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
      0o600
  in
  let saved = Unix.dup Unix.stderr in
  Unix.dup2 fd Unix.stderr;
  Unix.close fd;
  let v =
    Fun.protect
      ~finally:(fun () ->
        flush stderr;
        Unix.dup2 saved Unix.stderr;
        Unix.close saved)
      f
  in
  (v, read_file path)

(* Seed a duck file beside [store_path]: 200 expired saved
   listings mcp/tools/kNNNNN (marker kvvalNNNNN, stamped
   but aged past the 30-day TTL), one fresh stamped
   listing, one recent unstamped listing, one recent
   non-JSON listing, one future-dated unstamped listing
   (landed after the scan: kept), and one old non-prefix
   kv row (kept), so kv gets its own lazy segment. *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.kv_init db);
  let now = Sqlite_store.now_ms () in
  let old =
    Int64.sub now
      (Int64.of_int (Mcp_resilience.saved_ttl_ms + 60_000))
  in
  for i = 1 to 200 do
    die
      (Duck_db.kv_set db ~now_ms:old
         (Printf.sprintf "mcp/tools/k%05d" i)
         (Printf.sprintf
            "{\"updated\":1,\"tools\":[],\"marker\":\"kvval%05d\"}"
            i))
  done;
  die
    (Duck_db.kv_set db ~now_ms:now "mcp/tools/fresh"
       (Printf.sprintf "{\"updated\":%Ld,\"tools\":[]}" now));
  die (Duck_db.kv_set db ~now_ms:now "mcp/tools/unstamped" "{}");
  die (Duck_db.kv_set db ~now_ms:now "mcp/tools/garbage" "not json");
  die
    (Duck_db.kv_set db
       ~now_ms:(Int64.add now 86_400_000L)
       "mcp/tools/future" "{}");
  die
    (Duck_db.kv_set db ~now_ms:old "other/old"
       "{\"updated\":1}");
  die (Duck_db.create_index db "kv" "key");
  die (Duck_db.save db duck_path);
  duck_path

let () =
  let dir = temp_dir "duck_phase132" in
  let at name = Filename.concat dir name in
  Duck_backend.set_backend (Some Duck_backend.Duck);

  (* ---- clean duck: prune predicate unchanged ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  let (), err = capture_stderr dir (fun () -> Mcp_resilience.prune store) in
  check "clean prune silent" (err = "");
  check "clean prune drops expired listings"
    (Kv.get store "mcp/tools/k00042" = None
     && Kv.get store "mcp/tools/k00200" = None);
  check "clean prune drops unstamped and garbage listings"
    (Kv.get store "mcp/tools/unstamped" = None
     && Kv.get store "mcp/tools/garbage" = None);
  check "clean prune keeps fresh, future and non-prefix rows"
    (Kv.get store "mcp/tools/fresh" <> None
     && Kv.get store "mcp/tools/future" <> None
     && Kv.get store "other/old" <> None);
  let (), err = capture_stderr dir (fun () -> Mcp_resilience.prune store) in
  check "clean second prune silent no-op"
    (err = "" && Kv.get store "mcp/tools/fresh" <> None);
  Sqlite_store.close store;

  (* ---- corrupt kv segment: stderr, zero writes ---- *)
  let path = at "corrupt.db" in
  let duck_path = seed_duck path in
  let data = read_file duck_path in
  let corrupt =
    match find_sub data "kvval00042" with
    | Some pos -> flip data (pos + String.length "kvval00042" - 1)
    | None -> failwith "fixture marker not found"
  in
  write_file duck_path corrupt;
  let store = open_store path in
  let (), err = capture_stderr dir (fun () -> Mcp_resilience.prune store) in
  check "corrupt kv: prune reports classified failure on stderr"
    (contains err "kv duck backend: prune failed:");
  check "corrupt kv: prune wrote nothing"
    (read_file duck_path = corrupt);
  let (), err = capture_stderr dir (fun () -> Mcp_resilience.prune store) in
  check "corrupt kv: repeat prune still reports, still zero writes"
    (contains err "kv duck backend: prune failed:"
     && read_file duck_path = corrupt);
  check "corrupt file still classified corrupt on direct load"
    (match Duck_db.load duck_path with
     | Ok db -> (
         match Duck_db.kv_rows_classified db with
         | Error e -> e.Duck_db.kind = Duck_db.Corrupt_file
         | Ok _ -> false)
     | Error _ -> false);
  Sqlite_store.close store;

  (* ---- explicit sqlite: prune semantics unchanged ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let store = open_store (at "sqlite.db") in
  Kv.set store "mcp/tools/expired"
    (Json.Object [ ("updated", Json.Number "1") ]);
  Kv.set store "mcp/tools/unstamped" (Json.Object []);
  Kv.set store "mcp/tools/fresh"
    (Json.Object
       [ ("updated", Json.Number (Int64.to_string (Sqlite_store.now_ms ()))) ]);
  let old_ms =
    Int64.sub (Sqlite_store.now_ms ())
      (Int64.of_int (Mcp_resilience.saved_ttl_ms + 1000))
  in
  ignore
    (Sqlite_store.exec store
       ("UPDATE kv SET time_updated = " ^ Int64.to_string old_ms
       ^ " WHERE key IN ('mcp/tools/expired', \
          'mcp/tools/unstamped');"));
  Mcp_resilience.prune store;
  check "sqlite prune drops expired and unstamped, keeps fresh"
    (Kv.get store "mcp/tools/expired" = None
     && Kv.get store "mcp/tools/unstamped" = None
     && Kv.get store "mcp/tools/fresh" <> None);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Phase 120: space caller rewiring to the classified twins
   (Space_store, real caller server_media space_attach_db /
   space_write / space_purge).

   Grep of lib/ after phase 119: the space classified twins
   exist since phase 100, but Space_store still runs on the
   plain swallowing forms.  On a corrupt segment epoch_claim's
   insert-ignore probe sees None and blind-inserts a duplicate
   epoch row, then its read-back also sees None, so the caller
   keeps its process epoch; meta_rows/data_rows read as []
   silently, so attach reloads no floors and no rows, heads
   restart at 0 and the next space_write reuses low revisions
   over live data; persist_epoch/write_batch blind-insert
   duplicate (space,key) rows; purge's floor write likewise.
   This phase rewires every space duck call in Space_store to
   the classified twins: plain shapes keep their historical
   default (None/[]/unit) plus a stderr classified-failure
   line, writes refuse with zero writes, caller-shape refusals
   keep the historical "dropped" wording verbatim.  Messages
   verbatim, sqlite path unchanged.  Synthetic data only,
   isolated temp dir.

     dune build -j 2 test/test_duck_phase120.exe
     _build/default/test/test_duck_phase120.exe *)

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

let row space key value revision : Duck_domain.space_row =
  { Duck_domain.sp_space = space; sp_key = key; sp_value = value;
    sp_revision = revision }

(* epoch + floor meta rows, 200 data rows spvalNNNNN *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.space_init db);
  die
    (Duck_domain.space_upsert db (row "" "epoch" (Some "epoch-orig") 0L));
  die
    (Duck_domain.space_upsert db (row "" "floor:spc" (Some "7") 0L));
  for i = 1 to 200 do
    die
      (Duck_domain.space_upsert db
         (row "spc"
            (Printf.sprintf "key%05d" i)
            (Some (Printf.sprintf "spval%05d" i))
            (Int64.of_int i)))
  done;
  die (Duck_db.save db duck_path);
  duck_path

let corrupt_with store_path marker =
  let duck_path = seed_duck store_path in
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt;
  duck_path

let () =
  let dir = temp_dir "duck_phase120" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: shapes and semantics ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  check "clean epoch_claim stored epoch wins"
    (Space_store.epoch_claim store "epoch-new" = Some "epoch-orig");
  check "clean meta_rows epoch/floor"
    (List.assoc_opt "epoch" (Space_store.meta_rows store)
     = Some (Some "epoch-orig")
     && List.assoc_opt "floor:spc" (Space_store.meta_rows store)
        = Some (Some "7"));
  check "clean data_rows 200 ordered by revision"
    (let rows = Space_store.data_rows store in
     List.length rows = 200
     && (List.hd rows).Duck_domain.sp_key = "key00001"
     && (List.hd (List.rev rows)).Duck_domain.sp_key = "key00200"
     && (List.hd (List.rev rows)).Duck_domain.sp_revision = 200L);
  Space_store.write_batch store
    [ row "spc" "key00042" (Some "spval-upd") 201L;
      row "spc" "key00201" (Some "spval00201") 202L ];
  check "clean write_batch update+insert, no duplicates"
    (let rows = Space_store.data_rows store in
     List.length rows = 201
     && List.exists
          (fun r ->
            r.Duck_domain.sp_key = "key00042"
            && r.Duck_domain.sp_value = Some "spval-upd"
            && r.Duck_domain.sp_revision = 201L)
          rows);
  Space_store.persist_epoch store "epoch-persisted";
  check "clean persist_epoch updates meta value"
    (List.assoc_opt "epoch" (Space_store.meta_rows store)
     = Some (Some "epoch-persisted")
     && Space_store.epoch_claim store "epoch-other"
        = Some "epoch-persisted");
  Space_store.write_batch store [ row "spc" "key00001" None 203L ];
  Space_store.purge store ~space:"spc" ~highest:203;
  check "clean purge drops tombstone, raises floor"
    (let rows = Space_store.data_rows store in
     List.length rows = 200
     && not
          (List.exists
             (fun r -> r.Duck_domain.sp_key = "key00001")
             rows)
     && List.assoc_opt "floor:spc" (Space_store.meta_rows store)
        = Some (Some "203"));

  (* ---- corrupt space segment: plain defaults + stderr,
     writes refuse zero-write, no blind duplicate inserts ---- *)
  let path = at "corrupt.db" in
  let duck_path = corrupt_with path "spval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  let got, err =
    capture_stderr dir (fun () ->
        Space_store.epoch_claim store "epoch-new")
  in
  check "corrupt space: epoch_claim None, stderr, zero writes"
    (got = None && contains err "space" && contains err "failed"
     && read_file duck_path = before);
  let rows, err =
    capture_stderr dir (fun () -> Space_store.meta_rows store)
  in
  check "corrupt space: meta_rows [] but stderr reports failure"
    (rows = [] && contains err "space" && contains err "failed");
  let rows, err =
    capture_stderr dir (fun () -> Space_store.data_rows store)
  in
  check "corrupt space: data_rows [] but stderr reports failure"
    (rows = [] && contains err "space" && contains err "failed");
  let (), err =
    capture_stderr dir (fun () ->
        Space_store.persist_epoch store "epoch-new")
  in
  check "corrupt space: persist_epoch refused, zero writes"
    (contains err "space" && contains err "failed"
     && read_file duck_path = before);
  let (), err =
    capture_stderr dir (fun () ->
        Space_store.write_batch store
          [ row "spc" "key00042" (Some "spval-upd") 201L;
            row "spc" "key00201" (Some "spval00201") 202L ])
  in
  check "corrupt space: write_batch refused, zero writes"
    (contains err "space" && contains err "failed"
     && read_file duck_path = before);
  let (), err =
    capture_stderr dir (fun () ->
        Space_store.purge store ~space:"spc" ~highest:203)
  in
  check "corrupt space: purge refused, zero writes"
    (contains err "space" && contains err "failed"
     && read_file duck_path = before);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  check "sqlite epoch_claim/meta/data/write/persist/purge unchanged"
    (Space_store.epoch_claim store "epoch-sqlite"
     = Some "epoch-sqlite"
     && Space_store.epoch_claim store "epoch-other"
        = Some "epoch-sqlite"
     && (Space_store.write_batch store
           [ row "spc" "key1" (Some "v1") 1L;
             row "spc" "key2" None 2L ];
         List.length (Space_store.data_rows store) = 2)
     && (Space_store.persist_epoch store "epoch-sqlite2";
         List.assoc_opt "epoch" (Space_store.meta_rows store)
         = Some (Some "epoch-sqlite2"))
     && (Space_store.purge store ~space:"spc" ~highest:2;
         List.length (Space_store.data_rows store) = 1
         && List.assoc_opt "floor:spc" (Space_store.meta_rows store)
            = Some (Some "2")));

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

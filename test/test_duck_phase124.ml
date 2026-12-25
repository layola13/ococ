(* Phase 124: video_generation caller rewiring to the
   classified twins (real caller generate_ops video
   create/wait/cancel/tick).

   Grep of lib/ after phase 123: event/job/account_state/
   project_directory/workspace/session_part_store/
   session_asset_store have no OCaml callers, and
   session_message/session_part/session_asset inline faces
   inside sqlite_store are a much larger multi-family
   surface.  Video_generation has a real caller and one
   remaining plain face: [finish]'s conditional update
   reads/writes kv through plain Duck_db.kv_get/kv_set
   (load/store/remove/tick already ride the classified
   Kv surface from phase 107).  Plain kv_get swallows a
   corrupt kv segment as "no such job", so finish reports
   not-updated exactly as if the job had been cancelled --
   and the completed outcome's already-downloaded blobs
   are then deleted, silently.  Plain kv_set likewise
   hides why the write refused.  This phase rewires
   finish to kv_get_classified/kv_set_classified: the
   bool shape and the cancelled/missing cleanup are
   unchanged, a classified storage failure keeps the
   blobs (zero destructive writes) and logs a stderr
   failure line, and a caller-shape refusal logs the
   historical "write dropped" wording with the historical
   blob cleanup.  Sqlite path unchanged.  Synthetic data
   only, isolated temp dir.

     dune build -j 2 test/test_duck_phase124.exe
     _build/default/test/test_duck_phase124.exe *)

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

let corrupt_marker duck_path marker =
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt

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

let now = 1700000000000

let running ?(created = now) () : VG.record =
  VG.Running
    {
      remote = "remote-1";
      session_id = None;
      name = Some "cat.mp4";
      model = Json.Object [ ("id", Json.String "m1") ];
      location = Json.Object [];
      created;
    }

let status_of = function
  | Some (VG.Running _) -> "running"
  | Some (VG.Completed _) -> "completed"
  | Some (VG.Error_record r) -> "error:" ^ r.reason
  | None -> "none"

let public_status service id =
  match VG.public_job service id now with
  | Some json -> (
      match Json.find "status" json with
      | Some (Json.String s) -> s
      | _ -> "?")
  | None -> "none"

let blob_alive service id = VG.blob_bytes service id <> None

let () =
  let dir = temp_dir "duck_phase124" in
  let at name = Filename.concat dir name in
  let blob_dir = at "blobs" in
  Unix.mkdir blob_dir 0o700;

  (* ---- clean duck: store/load, finish completed,
     repeat finish cleanup, cancel ---- *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store (at "clean.db") in
  let service = VG.make_service ~db:store ~blob_dir in
  VG.store service "job1" (running ());
  check "clean duck load running"
    (status_of (VG.load service "job1") = "running");
  let blob1 =
    match VG.write_blob service ~mime:"video/mp4" "video-bytes-1" with
    | Ok id -> id
    | Error e -> failwith e
  in
  check "clean duck finish completed lands"
    (VG.finish service "job1" (running ())
       (VG.Completed_outcome [ blob1 ]) now
     && status_of (VG.load service "job1") = "completed"
     && public_status service "job1" = "completed"
     && blob_alive service blob1);
  let blob2 =
    match VG.write_blob service ~mime:"video/mp4" "video-bytes-2" with
    | Ok id -> id
    | Error e -> failwith e
  in
  check "clean duck repeat finish refused, blobs cleaned up"
    (not
       (VG.finish service "job1" (running ())
          (VG.Completed_outcome [ blob2 ]) now)
     && not (blob_alive service blob2)
     && status_of (VG.load service "job1") = "completed");
  VG.store service "job2" (running ());
  let callbacks : VG.callbacks =
    {
      status = (fun ~id:_ _ -> Ok (VG.Status_running VG.empty_progress));
      download = (fun ~id:_ _ -> Error ("failed", "unused"));
      cancel = (fun ~id:_ _ -> ());
      progress = (fun ~id:_ _ -> ());
    }
  in
  check "clean duck cancel running records cancelled"
    (VG.cancel service callbacks "job2" now
     && status_of (VG.load service "job2") = "error:cancelled");
  check "clean duck cancel missing is false"
    (not (VG.cancel service callbacks "nope" now));
  Sqlite_store.close store;

  (* ---- corrupt kv segment: finish must not read as
     cancelled, must not delete downloaded blobs, must
     write nothing, and must say so on stderr ---- *)
  let corrupt_path = at "corrupt.db" in
  let duck_path = corrupt_path ^ ".duck" in
  let seed = Duck_db.open_db () in
  die (Duck_db.kv_init seed);
  for i = 1 to 200 do
    die
      (Duck_db.kv_set seed ~now_ms:1L
         (Printf.sprintf "filler%05d" i)
         (Printf.sprintf "\"kvval%05d\"" i))
  done;
  die
    (Duck_db.kv_set seed ~now_ms:1L "video:jobc"
       (Json.to_string (VG.encode (running ()))));
  die (Duck_db.save seed duck_path);
  corrupt_marker duck_path "kvval00042";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store corrupt_path in
  let service = VG.make_service ~db:store ~blob_dir in
  let blob3 =
    match VG.write_blob service ~mime:"video/mp4" "video-bytes-3" with
    | Ok id -> id
    | Error e -> failwith e
  in
  let before = read_file duck_path in
  let updated, err =
    capture_stderr dir (fun () ->
        VG.finish service "jobc" (running ())
          (VG.Completed_outcome [ blob3 ]) now)
  in
  check "corrupt kv: finish completed refused, stderr reports failure"
    ((not updated) && contains err "video duck backend"
     && contains err "failed");
  check "corrupt kv: downloaded blob kept, zero writes"
    (blob_alive service blob3 && read_file duck_path = before);
  let updated, err =
    capture_stderr dir (fun () ->
        VG.finish service "jobc" (running ())
          (VG.Error_outcome ("failed", "boom")) now)
  in
  check "corrupt kv: finish error refused, stderr reports, zero writes"
    ((not updated) && contains err "video duck backend"
     && contains err "failed" && read_file duck_path = before);
  let cancelled, err =
    capture_stderr dir (fun () -> VG.cancel service callbacks "jobc" now)
  in
  check "corrupt kv: cancel keeps false shape, stderr reports"
    ((not cancelled) && contains err "failed");
  Sqlite_store.close store;

  (* ---- caller-shape refusal: oversize record keeps the
     historical write-dropped wording and blob cleanup,
     record stays running ---- *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let store = open_store (at "shape.db") in
  let service = VG.make_service ~db:store ~blob_dir in
  VG.store service "jobbig" (running ());
  let blob4 =
    match VG.write_blob service ~mime:"video/mp4" "video-bytes-4" with
    | Ok id -> id
    | Error e -> failwith e
  in
  let huge : VG.record =
    VG.Running
      {
        remote = "remote-1";
        session_id = None;
        name = None;
        model = Json.String (String.make (17 * 1024 * 1024) 'x');
        location = Json.Object [];
        created = now;
      }
  in
  let updated, err =
    capture_stderr dir (fun () ->
        VG.finish service "jobbig" huge
          (VG.Completed_outcome [ blob4 ]) now)
  in
  check "caller-shape: finish refused with write dropped wording"
    ((not updated) && contains err "write dropped");
  check "caller-shape: historical blob cleanup, record still running"
    (not (blob_alive service blob4)
     && status_of (VG.load service "jobbig") = "running");
  Sqlite_store.close store;

  (* ---- explicit sqlite backend: phase 170 finish is
     duck-only, sqlite kv untouched ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let path = at "sqlite.db" in
  let seed = Duck_db.open_db () in
  die (Duck_db.kv_init seed);
  die
    (Duck_db.kv_set seed ~now_ms:1L "video:jobs"
       (Json.to_string (VG.encode (running ()))));
  die
    (Duck_db.kv_set seed ~now_ms:1L "video:jobs2"
       (Json.to_string (VG.encode (running ()))));
  die (Duck_db.save seed (path ^ ".duck"));
  let store = open_store path in
  let service = VG.make_service ~db:store ~blob_dir in
  VG.store service "jobs2" (running ());
  let blob5 =
    match VG.write_blob service ~mime:"video/mp4" "video-bytes-5" with
    | Ok id -> id
    | Error e -> failwith e
  in
  check "sqlite switch: finish completed lands on duck"
    (VG.finish service "jobs" (running ())
       (VG.Completed_outcome [ blob5 ]) now
     && blob_alive service blob5
     && (match Kv.get store "video:jobs" with
         | Some json -> contains (Json.to_string json) "completed"
         | None -> false));
  let blob6 =
    match VG.write_blob service ~mime:"video/mp4" "video-bytes-6" with
    | Ok id -> id
    | Error e -> failwith e
  in
  check "sqlite backend: repeat finish refused, blobs cleaned up"
    (not
       (VG.finish service "jobs" (running ())
          (VG.Completed_outcome [ blob6 ]) now)
     && not (blob_alive service blob6));
  check "sqlite backend: cancel running records cancelled on duck"
    (VG.cancel service callbacks "jobs2" now
     && (match Duck_db.load (path ^ ".duck") with
         | Ok db -> (
             match Duck_db.kv_get db "video:jobs2" with
             | Some raw -> contains raw "cancelled"
             | None -> false)
         | Error _ -> false));
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

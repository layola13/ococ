(* Differential oracle: drives the real lib/video_generation.ml
   and real lib/json.ml over stub Kv/Sqlite_store/Blob_store
   faces (kv_stub.ml, sqlite_store_stub.ml,
   blob_store_stub.ml) mirroring the SLA port's injected host
   state. Prints the same lines as the SLA harness. *)
module VG = Video_generation

let out s = print_endline s
let b01 b = if b then "1" else "0"
let opt_s = function Some s -> s | None -> "-"
let opt_json = function Some j -> Json.to_string j | None -> "-"
let esc s = Json.to_string (Json.String s)

let record_s = function
  | None -> "-"
  | Some record -> Json.to_string (VG.encode record)

(* ---------- pure sections ---------- *)

let () =
  out "== consts";
  out ("prefix=" ^ VG.prefix);
  out ("leader_key=" ^ VG.leader_key);
  out ("leader_ttl_ms=" ^ string_of_int VG.leader_ttl_ms);
  out ("poll_interval_s=" ^ Printf.sprintf "%g" VG.poll_interval_s);
  out ("deadline_ms=" ^ string_of_int VG.deadline_ms);
  out ("retention_ms=" ^ string_of_int VG.retention_ms);
  out ("unsupported=" ^ VG.unsupported_message);
  List.iter
    (fun r -> out ("retryable " ^ esc r ^ " " ^ b01 (VG.retryable_reason r)))
    [ "provider"; "overloaded"; "rate_limit"; "failed"; "cancelled";
      "unknown"; ""; "Provider"; "rate-limit"; "provider " ];
  List.iter
    (fun m -> out ("kind " ^ esc m ^ " " ^ VG.blob_kind_of_mime m))
    [ "image/png"; "image/"; "image"; "video/mp4"; "video/"; "audio/mpeg";
      "audio"; "application/octet-stream"; ""; "IMAGE/png"; " image/png";
      "video"; "audios/x"; "images/x" ]

let model1 =
  Json.Object
    [ ("providerID", Json.String "p1"); ("modelID", Json.String "m1") ]

let loc1 = Json.Object [ ("directory", Json.String "/work") ]

let records =
  [
    ( "running_full",
      VG.Running
        { remote = "r-1"; session_id = Some "ses1"; name = Some "cat.mp4";
          model = model1; location = loc1; created = 1000000 } );
    ( "running_min",
      VG.Running
        { remote = ""; session_id = None; name = None; model = Json.Null;
          location = Json.Array []; created = 0 } );
    ( "running_session_only",
      VG.Running
        { remote = "r"; session_id = Some ""; name = None;
          model = Json.Number "1.50"; location = Json.String "x";
          created = -5 } );
    ( "completed",
      VG.Completed
        { blobs = [ "b1"; "b2" ]; finished = 2000000; model = model1;
          location = loc1; created = 1000000 } );
    ( "completed_empty",
      VG.Completed
        { blobs = []; finished = 0; model = Json.Bool true;
          location = Json.Null; created = 7 } );
    ( "error",
      VG.Error_record
        { reason = "failed"; error = "boom \"quoted\"\nline";
          finished = 3000000; model = model1; location = loc1;
          created = 1000000 } );
  ]

let () =
  out "== encode/decode roundtrip";
  List.iter
    (fun (label, record) ->
      let json = VG.encode record in
      out (label ^ " encode=" ^ Json.to_string json);
      out (label ^ " roundtrip=" ^ record_s (VG.decode json));
      out
        (label ^ " created=" ^ string_of_int (VG.created_of record)
        ^ " model=" ^ Json.to_string (VG.model_of record)
        ^ " location=" ^ Json.to_string (VG.location_of record)))
    records;
  out "== expired";
  List.iter
    (fun (label, record) ->
      List.iter
        (fun now ->
          out
            (label ^ " expired@" ^ string_of_int now ^ " "
            ^ b01 (VG.expired record now)))
        [ 0; 1000000; 1000000 + VG.deadline_ms + VG.retention_ms - 1;
          1000000 + VG.deadline_ms + VG.retention_ms;
          2000000 + VG.retention_ms - 1; 2000000 + VG.retention_ms;
          3000000 + VG.retention_ms; -1 ])
    records

let decode_cases =
  let obj fields = Json.Object fields in
  let base status extra =
    obj
      ([ ("status", Json.String status) ] @ extra
      @ [ ("model", model1); ("location", loc1);
          ("created", Json.Number "1000000") ])
  in
  [
    ("null", Json.Null);
    ("array", Json.Array []);
    ("string", Json.String "running");
    ("number", Json.Number "3");
    ("empty_obj", obj []);
    ("running_ok", base "running" [ ("remote", Json.String "r9") ]);
    ( "running_full",
      base "running"
        [ ("remote", Json.String "r9"); ("sessionID", Json.String "s");
          ("name", Json.String "n.mp4"); ("extra", Json.Number "1") ] );
    ("running_no_remote", base "running" []);
    ("running_remote_num", base "running" [ ("remote", Json.Number "4") ]);
    ( "running_session_num",
      base "running"
        [ ("remote", Json.String "r"); ("sessionID", Json.Number "4");
          ("name", Json.Null) ] );
    ( "completed_ok",
      base "completed"
        [ ("blobs", Json.Array [ Json.String "a"; Json.String "b" ]);
          ("finished", Json.Number "2000000") ] );
    ( "completed_empty_blobs",
      base "completed"
        [ ("blobs", Json.Array []); ("finished", Json.Number "5") ] );
    ( "completed_mixed_blobs",
      base "completed"
        [ ("blobs", Json.Array [ Json.String "a"; Json.Number "2" ]);
          ("finished", Json.Number "5") ] );
    ( "completed_blobs_str",
      base "completed"
        [ ("blobs", Json.String "a"); ("finished", Json.Number "5") ] );
    ("completed_no_finished", base "completed" [ ("blobs", Json.Array []) ]);
    ( "completed_finished_str",
      base "completed"
        [ ("blobs", Json.Array []); ("finished", Json.String "5") ] );
    ( "error_ok",
      base "error"
        [ ("reason", Json.String "failed"); ("error", Json.String "e");
          ("finished", Json.Number "9") ] );
    ( "error_no_reason",
      base "error"
        [ ("error", Json.String "e"); ("finished", Json.Number "9") ] );
    ( "error_no_error",
      base "error"
        [ ("reason", Json.String "failed"); ("finished", Json.Number "9") ] );
    ( "error_no_finished",
      base "error"
        [ ("reason", Json.String "failed"); ("error", Json.String "e") ] );
    ("unknown_status", base "queued" [ ("remote", Json.String "r") ]);
    ("status_case", base "Running" [ ("remote", Json.String "r") ]);
    ( "no_model",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("location", loc1); ("created", Json.Number "1") ] );
    ( "no_location",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("created", Json.Number "1") ] );
    ( "no_created",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1) ] );
    ( "created_float",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "1000000.9") ] );
    ( "created_neg_float",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "-1.9") ] );
    ( "created_exp",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "1e6") ] );
    ( "created_huge",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "1e30") ] );
    ( "created_inf_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "inf") ] );
    ( "created_nan_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "nan") ] );
    ( "created_plus_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "+42") ] );
    ( "created_bad_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "12x") ] );
    ( "created_plus_space_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "+ 42") ] );
    ( "created_neg_nan_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "-nan") ] );
    ( "created_nan_payload_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "nan(1)") ] );
    ( "created_hex_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "0x1p6") ] );
    ( "created_underscore_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "1_000") ] );
    ( "created_lead_space_raw",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.Number " 42") ] );
    ( "created_string",
      obj
        [ ("status", Json.String "running"); ("remote", Json.String "r");
          ("model", model1); ("location", loc1);
          ("created", Json.String "1000000") ] );
    ( "dup_status_first_wins",
      obj
        [ ("status", Json.String "error"); ("status", Json.String "running");
          ("remote", Json.String "r"); ("reason", Json.String "failed");
          ("error", Json.String "e"); ("finished", Json.Number "9");
          ("model", model1); ("location", loc1);
          ("created", Json.Number "1") ] );
    ( "finished_float",
      base "completed"
        [ ("blobs", Json.Array []); ("finished", Json.Number "5.99") ] );
  ]

let () =
  out "== decode matrix";
  List.iter
    (fun (label, json) -> out (label ^ " -> " ^ record_s (VG.decode json)))
    decode_cases

let () =
  out "== video_path";
  List.iter
    (fun (file, index) ->
      out
        ("vp " ^ esc file ^ " " ^ string_of_int index ^ " -> "
        ^ esc (VG.video_path file index)))
    [
      ("cat.mp4", 0); ("cat.mp4", 1); ("cat.mp4", 12); ("cat", 1);
      ("cat.", 1); (".mp4", 1); (".hidden.mp4", 2); ("a/b/cat.mp4", 1);
      ("a/b.c/cat", 1); ("a/b.c/cat.d", 3); ("x.tar.gz", 1);
      ("a/cat.mp4/", 1); ("", 1); ("", 0); ("/cat.mp4", 1);
      ("//server/share/cat.mp4", 1); ("//server/share/cat", 1);
      ("//server/share/.mp4", 1); ("//server/share/..", 1);
      ("//server/share/.", 1); ("C:\\videos\\cat.mp4", 1);
      ("C:/videos/cat.mp4", 2); ("c:\\cat", 1); ("C:cat.mp4", 1);
      ("1:\\cat.mp4", 1); ("\\\\server\\share\\cat.mp4", 1);
      ("\\\\server\\share\\cat", 1); ("\\\\server\\share\\.hidden", 1);
      ("D:\\a.b\\cat", 1); ("D:\\a.b\\cat.mp4", 1); ("dir\\cat.mp4", 1);
      ("cat.mp4", -1); ("..mp4", 1); ("a/..mp4", 1); ("...", 1);
      ("a/...b", 1); (".a.b", 1); ("Z:\\", 1); ("Z:\\.mp4", 1);
      ("//", 1); ("\\\\", 1); ("a//b.mp4", 1); ("cat.MP4", 1);
    ]

let pf = VG.empty_progress

let progress_cases =
  [
    ("empty", pf);
    ("queued", { pf with queue_position = Some 3.0 });
    ("queued_round", { pf with queue_position = Some 2.5 });
    ("queued_wait", { pf with queue_position = Some 1.0; queue_wait_seconds = Some 44.6 });
    ("queued_wait_zero", { pf with queue_position = Some 1.0; queue_wait_seconds = Some 0.0 });
    ("queued_wait_neg", { pf with queue_position = Some 1.0; queue_wait_seconds = Some (-5.0) });
    ("queue_zero", { pf with queue_position = Some 0.0 });
    ("queue_neg", { pf with queue_position = Some (-2.0) });
    ("queue_nan", { pf with queue_position = Some nan });
    ("queue_inf", { pf with queue_position = Some infinity });
    ("queue_huge", { pf with queue_position = Some 1e20 });
    ("queued_beats_phase", { pf with queue_position = Some 2.0; phase = Some "refining"; refine_step = Some 1.0; refine_total = Some 9.0 });
    ("refining", { pf with phase = Some "refining" });
    ("refining_case", { pf with phase = Some "ReFiNiNg"; refine_step = Some 3.0; refine_total = Some 10.0 });
    ("refining_step_only", { pf with phase = Some "refining"; refine_step = Some 3.0 });
    ("refining_total_only", { pf with phase = Some "refining"; refine_total = Some 10.0 });
    ("refining_round", { pf with phase = Some "refining"; refine_step = Some 2.5; refine_total = Some 9.5 });
    ("rendered", { pf with rendered_seconds = Some 12.4 });
    ("rendered_zero", { pf with rendered_seconds = Some 0.0 });
    ("rendered_neg", { pf with rendered_seconds = Some (-3.5) });
    ("window", { pf with window = Some 2.0; total_windows = Some 5.0 });
    ("window_only", { pf with window = Some 2.0 });
    ("window_total_zero", { pf with window = Some 2.0; total_windows = Some 0.0 });
    ("step", { pf with step = Some 7.0; total_steps = Some 20.0 });
    ("step_total_zero", { pf with step = Some 7.0; total_steps = Some 0.0 });
    ("step_total_neg", { pf with step = Some 7.0; total_steps = Some (-1.0) });
    ("all_parts", { pf with rendered_seconds = Some 5.0; window = Some 1.0; total_windows = Some 4.0; step = Some 3.0; total_steps = Some 9.0 });
    ("phase_word", { pf with phase = Some "encoding" });
    ("phase_capital", { pf with phase = Some "Encoding" });
    ("phase_empty", { pf with phase = Some "" });
    ("phase_one_char", { pf with phase = Some "x" });
    ("phase_digit", { pf with phase = Some "3d-render" });
    ("phase_utf8", { pf with phase = Some "\xc3\xa9tude" });
    ("phase_with_parts", { pf with phase = Some "encoding"; rendered_seconds = Some 1.0 });
    ("progress_only", { pf with progress = Some 0.42 });
    ("progress_zero", { pf with progress = Some 0.0 });
    ("progress_g", { pf with progress = Some 1234567.0 });
    ("progress_small", { pf with progress = Some 0.000012345 });
    ("progress_nan", { pf with progress = Some nan });
    ("progress_inf", { pf with progress = Some infinity });
    ("progress_neg_zero", { pf with progress = Some (-0.0) });
    ("eta_only", { pf with eta_seconds = Some 90.0 });
    ("eta_zero", { pf with eta_seconds = Some 0.0 });
    ("previews", { pf with preview_urls = [ "https://x/1.jpg"; "https://x/2.jpg" ] });
    ("previews_empty_str", { pf with preview_urls = [ "" ] });
    ("refining_progress_fallback", { pf with phase = Some "refining"; refine_step = Some 3.0; refine_total = Some 10.0 });
    ("refining_progress_zero_total", { pf with phase = Some "refining"; refine_step = Some 3.0; refine_total = Some 0.0 });
    ("window_progress_fallback", { pf with window = Some 2.0; total_windows = Some 5.0 });
    ("step_progress_fallback", { pf with step = Some 7.0; total_steps = Some 20.0 });
    ("window_beats_step", { pf with window = Some 2.0; total_windows = Some 5.0; step = Some 7.0; total_steps = Some 20.0 });
    ("window_zero_total_step", { pf with window = Some 2.0; total_windows = Some 0.0; step = Some 7.0; total_steps = Some 20.0 });
    ("explicit_progress_beats_refine", { pf with progress = Some 0.5; phase = Some "refining"; refine_step = Some 3.0; refine_total = Some 10.0 });
    ("queued_phase_in_progress", { pf with queue_position = Some 4.0; eta_seconds = Some 30.0 });
    ("queued_with_phase", { pf with queue_position = Some 4.0; phase = Some "waiting" });
    ("full", { pf with queue_position = Some 0.0; phase = Some "rendering"; rendered_seconds = Some 8.0; window = Some 2.0; total_windows = Some 6.0; step = Some 11.0; total_steps = Some 30.0; progress = Some 0.35; eta_seconds = Some 42.5; preview_urls = [ "u1" ] });
  ]

let () =
  out "== progress";
  List.iter
    (fun (label, status) ->
      out (label ^ " message=" ^ opt_s (VG.format_video_message status));
      out (label ^ " job_progress=" ^ opt_json (VG.to_job_progress status)))
    progress_cases

(* ---------- service scenarios ---------- *)

let svc_counter = ref 0

let fresh_service () =
  incr svc_counter;
  let dir =
    Printf.sprintf "/tmp/vg_oracle_%d_%d" (Unix.getpid ()) !svc_counter
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
  let db = Sqlite_store.make () in
  VG.make_service ~db ~blob_dir:dir

let replace_all s from repl =
  let flen = String.length from in
  if flen = 0 then s
  else
    let buf = Buffer.create (String.length s) in
    let i = ref 0 in
    while !i < String.length s do
      if
        !i + flen <= String.length s
        && String.sub s !i flen = from
      then begin
        Buffer.add_string buf repl;
        i := !i + flen
      end
      else begin
        Buffer.add_char buf s.[!i];
        i := !i + 1
      end
    done;
    Buffer.contents buf

let dump svc =
  let mask s = replace_all s svc.VG.owner "<owner>" in
  List.iter (fun line -> out ("log " ^ mask line)) !(svc.VG.db.Sqlite_store.log);
  svc.VG.db.Sqlite_store.log := [];
  let keys =
    Hashtbl.fold (fun k _ acc -> k :: acc) svc.VG.db.Sqlite_store.kv []
    |> List.sort String.compare
  in
  List.iter
    (fun k ->
      out ("kv " ^ k ^ " = " ^ mask (Hashtbl.find svc.VG.db.Sqlite_store.kv k)))
    keys;
  let blobs =
    List.sort
      (fun a b -> String.compare a.Sqlite_store.id b.Sqlite_store.id)
      svc.VG.db.Sqlite_store.blobs
  in
  List.iter
    (fun e ->
      out
        ("blob " ^ e.Sqlite_store.id ^ " hash=" ^ e.Sqlite_store.hash
        ^ " info=" ^ Json.to_string e.Sqlite_store.info ^ " content="
        ^ esc e.Sqlite_store.content))
    blobs;
  let files =
    Sys.readdir svc.VG.blob_dir |> Array.to_list |> List.sort String.compare
  in
  List.iter (fun f -> out ("file " ^ f)) files;
  let checking =
    Hashtbl.fold (fun k () acc -> k :: acc) svc.VG.checking []
    |> List.sort String.compare
  in
  out
    ("state checking=[" ^ String.concat "," checking ^ "] polling="
    ^ b01 svc.VG.polling ^ " wake=" ^ b01 svc.VG.wake)

let hash_a = String.make 64 'a'
let hash_b = String.make 64 'b'
let hash_c = "0123456789abcdef" ^ String.make 48 'c'

let seed_blob svc id hash info content create_file =
  svc.VG.db.Sqlite_store.blobs <-
    { Sqlite_store.id; hash; info; content }
    :: svc.VG.db.Sqlite_store.blobs;
  if create_file then begin
    let oc = open_out_bin (Filename.concat svc.VG.blob_dir hash) in
    output_string oc content;
    close_out oc
  end

let blob_info_json id =
  Json.Object
    [ ("type", Json.String "video"); ("id", Json.String id);
      ("mime", Json.String "video/mp4"); ("bytes", Json.Number "4") ]

type status_outcome =
  | S_ok of VG.provider_status
  | S_err of string
  | S_raise

type download_outcome =
  | D_ok of VG.downloaded list
  | D_err of string * string
  | D_raise

type script = {
  status : status_outcome list ref;
  download : download_outcome list ref;
  cancel_raises : bool ref;
  progress_raises : bool ref;
}

let make_script () =
  { status = ref []; download = ref []; cancel_raises = ref false;
    progress_raises = ref false }

let callbacks_of svc script : VG.callbacks =
  {
    status =
      (fun ~id job ->
        Sqlite_store.log_line svc.VG.db
          ("cb_status id=" ^ id ^ " job="
          ^ Json.to_string (VG.encode job));
        match !(script.status) with
        | head :: rest ->
            script.status := rest;
            (match head with
            | S_ok s -> Ok s
            | S_err e -> Error e
            | S_raise -> raise (Failure "status boom"))
        | [] -> Error "no status script");
    download =
      (fun ~id job ->
        Sqlite_store.log_line svc.VG.db
          ("cb_download id=" ^ id ^ " job="
          ^ Json.to_string (VG.encode job));
        match !(script.download) with
        | head :: rest ->
            script.download := rest;
            (match head with
            | D_ok v -> Ok v
            | D_err (r, m) -> Error (r, m)
            | D_raise -> raise (Failure "download boom"))
        | [] -> Error ("unknown", "no download script"));
    cancel =
      (fun ~id job ->
        Sqlite_store.log_line svc.VG.db
          ("cb_cancel id=" ^ id ^ " job="
          ^ Json.to_string (VG.encode job));
        if !(script.cancel_raises) then raise (Failure "cancel boom"));
    progress =
      (fun ~id progress ->
        Sqlite_store.log_line svc.VG.db
          ("cb_progress id=" ^ id ^ " progress=" ^ Json.to_string progress);
        if !(script.progress_raises) then raise (Failure "progress boom"));
  }

let wait_until label pred =
  let rec go n =
    if pred () then ()
    else if n <= 0 then out ("WAIT-TIMEOUT " ^ label)
    else begin
      Thread.delay 0.01;
      go (n - 1)
    end
  in
  go 300

let settle svc =
  wait_until "checking" (fun () -> Hashtbl.length svc.VG.checking = 0);
  Thread.delay 0.05

let running_rec ?(remote = "r-1") ?session_id ?name ?(created = 1000000) () =
  VG.Running { remote; session_id; name; model = model1; location = loc1; created }

let seed_running svc id record =
  Sqlite_store.seed svc.VG.db (VG.prefix ^ id)
    (Json.to_string (VG.encode record))

let () =
  out "== make_service";
  let svc = fresh_service () in
  let digits_masked =
    String.map (fun c -> if c >= '0' && c <= '9' then '#' else c) svc.VG.owner
  in
  (* collapse digit runs *)
  let collapsed =
    let buf = Buffer.create 16 in
    let prev = ref ' ' in
    String.iter
      (fun c ->
        if not (c = '#' && !prev = '#') then Buffer.add_char buf c;
        prev := c)
      digits_masked;
    Buffer.contents buf
  in
  out ("owner_shape=" ^ collapsed);
  out ("blob_file=" ^ Filename.basename (VG.blob_file svc hash_a));
  out ("polling=" ^ b01 svc.VG.polling ^ " wake=" ^ b01 svc.VG.wake)

let list_tree root =
  let rec go prefix dir =
    Sys.readdir dir |> Array.to_list |> List.sort String.compare
    |> List.concat_map (fun name ->
           let path = Filename.concat dir name in
           let rel = if prefix = "" then name else prefix ^ "/" ^ name in
           if Sys.is_directory path then (rel ^ "/") :: go rel path
           else [ rel ])
  in
  go "" root

let () =
  out "== mkdir_p";
  let svc = fresh_service () in
  let root = svc.VG.blob_dir in
  let attempt label path =
    let raised =
      try
        VG.mkdir_p path;
        "0"
      with Unix.Unix_error _ -> "1"
    in
    out ("mkdir_p " ^ label ^ " raised=" ^ raised)
  in
  attempt "nested" (root ^ "/a/b/c");
  attempt "again" (root ^ "/a/b/c");
  attempt "existing_parent" (root ^ "/a/b/d");
  attempt "root" "/";
  attempt "dot" ".";
  attempt "empty" "";
  let oc = open_out_bin (root ^ "/afile") in
  output_string oc "x";
  close_out oc;
  attempt "under_file" (root ^ "/afile/sub");
  attempt "file_itself" (root ^ "/afile");
  attempt "trailing_slash" (root ^ "/e/f/");
  List.iter (fun p -> out ("tree " ^ p)) (list_tree root)

let () =
  out "== load/store/remove/public_job";
  let svc = fresh_service () in
  out ("load_missing=" ^ record_s (VG.load svc "nope"));
  VG.store svc "j1" (running_rec ~session_id:"ses1" ~name:"cat.mp4" ());
  out ("load_j1=" ^ record_s (VG.load svc "j1"));
  out ("public_running=" ^ opt_json (VG.public_job svc "j1" 1001000));
  out
    ("public_running_expired="
    ^ opt_json
        (VG.public_job svc "j1"
           (1000000 + VG.deadline_ms + VG.retention_ms)));
  VG.store svc "j1"
    (VG.Error_record
       { reason = "failed"; error = "boom"; finished = 2000000;
         model = model1; location = loc1; created = 1000000 });
  out ("public_error=" ^ opt_json (VG.public_job svc "j1" 2001000));
  out
    ("public_error_expired="
    ^ opt_json (VG.public_job svc "j1" (2000000 + VG.retention_ms)));
  seed_blob svc "blob1" hash_a (blob_info_json "blob1") "DATA" true;
  seed_blob svc "blob2" hash_b (blob_info_json "blob2") "DATA2" false;
  seed_blob svc "blob3" "not-a-hash" (blob_info_json "blob3") "DATA3" true;
  VG.store svc "j2"
    (VG.Completed
       { blobs = [ "blob1"; "blob2"; "blob3"; "missing" ];
         finished = 2000000; model = model1; location = loc1;
         created = 1000000 });
  out ("public_completed=" ^ opt_json (VG.public_job svc "j2" 2001000));
  VG.store svc "j3"
    (VG.Completed
       { blobs = [ "blob2"; "missing" ]; finished = 2000000; model = model1;
         location = loc1; created = 1000000 });
  out ("public_completed_all_gone=" ^ opt_json (VG.public_job svc "j3" 2001000));
  VG.store svc "j4"
    (VG.Completed
       { blobs = []; finished = 2000000; model = model1; location = loc1;
         created = 1000000 });
  out ("public_completed_empty=" ^ opt_json (VG.public_job svc "j4" 2001000));
  Sqlite_store.seed svc.VG.db "video:corrupt" "{not json";
  out ("load_corrupt=" ^ record_s (VG.load svc "corrupt"));
  out ("public_corrupt=" ^ opt_json (VG.public_job svc "corrupt" 2001000));
  Sqlite_store.seed svc.VG.db "video:wrongshape" "{\"status\":\"running\"}";
  out ("load_wrongshape=" ^ record_s (VG.load svc "wrongshape"));
  VG.remove_record svc "j1";
  out ("load_removed=" ^ record_s (VG.load svc "j1"));
  VG.remove_record svc "j1";
  dump svc

let () =
  out "== blob faces";
  let svc = fresh_service () in
  svc.VG.db.Sqlite_store.write_script <-
    [
      Sqlite_store.Write_ok (blob_info_json "w1", hash_a, true);
      Sqlite_store.Write_err (0, "w2");
      Sqlite_store.Write_err (1, "w3");
      Sqlite_store.Write_err (2, "");
      Sqlite_store.Write_err (3, "disk full");
      Sqlite_store.Write_ok
        (Json.Object [ ("type", Json.String "video") ], hash_b, true);
      Sqlite_store.Write_ok
        (Json.Object [ ("id", Json.Number "7") ], hash_b, false);
    ];
  let show label = function
    | Ok id -> out (label ^ " ok " ^ id)
    | Error e -> out (label ^ " error " ^ e)
  in
  show "write1"
    (VG.write_blob svc ~session_id:"ses1" ~name:"cat.mp4"
       ~mime:"video/mp4" "DATA");
  show "write2" (VG.write_blob svc "DATA");
  show "write3" (VG.write_blob svc ~mime:"video/webm" "DATA");
  show "write4" (VG.write_blob svc "DATA");
  show "write5" (VG.write_blob svc "DATA");
  show "write6_no_id" (VG.write_blob svc "DATA");
  show "write7_num_id" (VG.write_blob svc "DATA");
  show "write8_no_script" (VG.write_blob svc "DATA");
  out ("info_w1=" ^ opt_json (VG.blob_info svc "w1"));
  out ("bytes_w1=" ^ opt_s (VG.blob_bytes svc "w1"));
  out ("info_missing=" ^ opt_json (VG.blob_info svc "nope"));
  out ("bytes_missing=" ^ opt_s (VG.blob_bytes svc "nope"));
  VG.remove_blob svc "w1";
  out ("info_after_remove=" ^ opt_json (VG.blob_info svc "w1"));
  VG.remove_blob svc "w1";
  seed_blob svc "shared1" hash_c (blob_info_json "shared1") "SHARED" true;
  seed_blob svc "shared2" hash_c (blob_info_json "shared2") "SHARED" false;
  VG.remove_blob svc "shared1";
  out ("bytes_shared2=" ^ opt_s (VG.blob_bytes svc "shared2"));
  VG.remove_blob svc "shared2";
  dump svc

let () =
  out "== finish";
  let svc = fresh_service () in
  let job = running_rec () in
  seed_running svc "f1" job;
  out
    ("finish_completed="
    ^ b01
        (VG.finish svc "f1" job (VG.Completed_outcome [ "b1"; "b2" ]) 2000000));
  out ("load_f1=" ^ record_s (VG.load svc "f1"));
  out
    ("finish_again_error="
    ^ b01
        (VG.finish svc "f1" job (VG.Error_outcome ("failed", "late")) 2001000));
  out ("load_f1_after=" ^ record_s (VG.load svc "f1"));
  seed_running svc "f2" job;
  out
    ("finish_error="
    ^ b01
        (VG.finish svc "f2" job (VG.Error_outcome ("cancelled", "no")) 2002000));
  out ("load_f2=" ^ record_s (VG.load svc "f2"));
  (* cancelled meanwhile: completed outcome drops its blobs *)
  seed_blob svc "drop1" hash_a (blob_info_json "drop1") "D1" true;
  seed_blob svc "drop2" hash_b (blob_info_json "drop2") "D2" true;
  out
    ("finish_completed_not_running="
    ^ b01
        (VG.finish svc "f2" job
           (VG.Completed_outcome [ "drop1"; "drop2" ]) 2003000));
  out ("info_drop1=" ^ opt_json (VG.blob_info svc "drop1"));
  out
    ("finish_missing="
    ^ b01 (VG.finish svc "ghost" job (VG.Completed_outcome []) 2004000));
  Sqlite_store.seed svc.VG.db "video:corrupt" "{oops";
  out
    ("finish_corrupt="
    ^ b01
        (VG.finish svc "corrupt" job
           (VG.Error_outcome ("failed", "x")) 2005000));
  seed_running svc "f3" job;
  svc.VG.db.Sqlite_store.exec_error <- true;
  seed_blob svc "drop3" hash_c (blob_info_json "drop3") "D3" true;
  out
    ("finish_exec_error="
    ^ b01
        (VG.finish svc "f3" job (VG.Completed_outcome [ "drop3" ]) 2006000));
  out ("load_f3=" ^ record_s (VG.load svc "f3"));
  svc.VG.db.Sqlite_store.exec_error <- false;
  svc.VG.db.Sqlite_store.exec_blank_lines <- true;
  seed_blob svc "drop4" hash_a (blob_info_json "drop4") "D4" true;
  out
    ("finish_blank_lines="
    ^ b01
        (VG.finish svc "f3" job (VG.Completed_outcome [ "drop4" ]) 2007000));
  out ("load_f3_blank=" ^ record_s (VG.load svc "f3"));
  svc.VG.db.Sqlite_store.exec_blank_lines <- false;
  dump svc

let video bytes mime = { VG.bytes; mime; duration_ms = None }

let run_check label svc script id now =
  let raised =
    try
      VG.check svc (callbacks_of svc script) ~retry_delay_s:0.001 id now;
      "0"
    with _ -> "1"
  in
  out ("check " ^ label ^ " raised=" ^ raised)

let () =
  out "== check basics";
  let svc = fresh_service () in
  let script = make_script () in
  run_check "missing" svc script "ghost" 1001000;
  VG.store svc "done"
    (VG.Completed
       { blobs = []; finished = 1000500; model = model1; location = loc1;
         created = 1000000 });
  run_check "completed_record" svc script "done" 1001000;
  seed_running svc "c1" (running_rec ());
  script.status := [ S_ok (VG.Status_running { pf with queue_position = Some 2.0; queue_wait_seconds = Some 30.0 }) ];
  run_check "running_progress" svc script "c1" 1001000;
  script.status := [ S_ok (VG.Status_running pf) ];
  run_check "running_no_progress" svc script "c1" 1002000;
  script.status := [ S_err "provider down" ];
  run_check "status_error_retried_later" svc script "c1" 1003000;
  script.status := [ S_ok (VG.Status_failed "render exploded") ];
  run_check "failed" svc script "c1" 1004000;
  out ("load_c1=" ^ record_s (VG.load svc "c1"));
  seed_running svc "c2" (running_rec ~remote:"r-2" ());
  script.status := [ S_ok (VG.Status_other "expired") ];
  run_check "other" svc script "c2" 1005000;
  out ("load_c2=" ^ record_s (VG.load svc "c2"));
  seed_running svc "c3" (running_rec ~remote:"r-3" ~created:1000000 ());
  run_check "deadline_exact" svc script "c3" (1000000 + VG.deadline_ms);
  out ("load_c3=" ^ record_s (VG.load svc "c3"));
  seed_running svc "c4" (running_rec ~remote:"r-4" ~created:1000000 ());
  script.status := [ S_ok (VG.Status_running pf) ];
  run_check "before_deadline" svc script "c4" (1000000 + VG.deadline_ms - 1);
  seed_running svc "c5" (running_rec ~remote:"r-5" ());
  script.status := [ S_raise ];
  run_check "status_raise" svc script "c5" 1006000;
  out ("load_c5=" ^ record_s (VG.load svc "c5"));
  script.status := [ S_ok (VG.Status_running { pf with rendered_seconds = Some 3.0 }) ];
  script.progress_raises := true;
  run_check "progress_raise" svc script "c5" 1007000;
  script.progress_raises := false;
  dump svc

let () =
  out "== check download";
  let svc = fresh_service () in
  let script = make_script () in
  seed_running svc "d1"
    (running_rec ~session_id:"ses9" ~name:"cat.mp4" ());
  script.status := [ S_ok VG.Status_completed ];
  script.download :=
    [ D_ok [ video "VID1" "video/mp4"; video "VID2" "video/webm" ] ];
  svc.VG.db.Sqlite_store.write_script <-
    [
      Sqlite_store.Write_ok (blob_info_json "v1", hash_a, true);
      Sqlite_store.Write_ok (blob_info_json "v2", hash_b, true);
    ];
  run_check "completed_two" svc script "d1" 2000000;
  out ("load_d1=" ^ record_s (VG.load svc "d1"));
  out ("public_d1=" ^ opt_json (VG.public_job svc "d1" 2001000));
  seed_running svc "d2" (running_rec ~remote:"r-d2" ());
  script.status := [ S_ok VG.Status_completed ];
  script.download := [ D_ok [] ];
  run_check "completed_zero_videos" svc script "d2" 2002000;
  out ("load_d2=" ^ record_s (VG.load svc "d2"));
  out ("public_d2=" ^ opt_json (VG.public_job svc "d2" 2003000));
  seed_running svc "d3" (running_rec ~remote:"r-d3" ~name:"dog.mov" ());
  script.status := [ S_ok VG.Status_completed ];
  script.download := [ D_ok [ video "VID" "video/mp4"; video "" "video/mp4" ] ];
  svc.VG.db.Sqlite_store.write_script <-
    [ Sqlite_store.Write_ok (blob_info_json "v3", hash_c, true) ];
  run_check "empty_second_video" svc script "d3" 2004000;
  out ("load_d3=" ^ record_s (VG.load svc "d3"));
  out ("info_v3=" ^ opt_json (VG.blob_info svc "v3"));
  seed_running svc "d4" (running_rec ~remote:"r-d4" ());
  script.status := [ S_ok VG.Status_completed ];
  script.download :=
    [ D_ok [ video "VID" "video/mp4"; video "VID2" "video/mp4"; video "VID3" "video/mp4" ] ];
  svc.VG.db.Sqlite_store.write_script <-
    [
      Sqlite_store.Write_ok (blob_info_json "v4", hash_a, true);
      Sqlite_store.Write_err (3, "disk full");
    ];
  run_check "write_fails_second" svc script "d4" 2005000;
  out ("load_d4=" ^ record_s (VG.load svc "d4"));
  out ("info_v4=" ^ opt_json (VG.blob_info svc "v4"));
  dump svc

let () =
  out "== check download retries";
  let svc = fresh_service () in
  let script = make_script () in
  let scenario label id downloads writes =
    seed_running svc id (running_rec ~remote:("r-" ^ id) ());
    script.status := [ S_ok VG.Status_completed ];
    script.download := downloads;
    svc.VG.db.Sqlite_store.write_script <- writes;
    run_check label svc script id 2000000;
    out ("load_" ^ id ^ "=" ^ record_s (VG.load svc id))
  in
  scenario "retry_then_ok" "r1"
    [ D_err ("provider", "try again"); D_ok [ video "VID" "video/mp4" ] ]
    [ Sqlite_store.Write_ok (blob_info_json "rv1", hash_a, true) ];
  scenario "retry_twice_then_ok" "r2"
    [
      D_err ("overloaded", "busy");
      D_err ("rate_limit", "slow down");
      D_ok [ video "VID" "video/mp4" ];
    ]
    [ Sqlite_store.Write_ok (blob_info_json "rv2", hash_b, true) ];
  scenario "retry_exhausted" "r3"
    [
      D_err ("provider", "first");
      D_err ("provider", "second");
      D_err ("provider", "third");
    ]
    [];
  scenario "nonretryable" "r4" [ D_err ("failed", "nope") ] [];
  scenario "retry_then_nonretryable" "r5"
    [ D_err ("provider", "first"); D_err ("auth", "bad key") ] [];
  scenario "download_raise" "r6" [ D_raise ] [];
  out ("load_r6_after_raise=" ^ record_s (VG.load svc "r6"));
  dump svc

let () =
  out "== tick";
  let svc = fresh_service () in
  let script = make_script () in
  VG.tick svc (callbacks_of svc script) ~retry_delay_s:0.001 1001000;
  out "tick_empty done";
  dump svc;
  (* prune + completed/error records, no running: no lease claim *)
  Sqlite_store.seed svc.VG.db "video:corrupt" "{bad";
  Sqlite_store.seed svc.VG.db "video:wrongshape" "{\"status\":\"running\"}";
  VG.store svc "old_done"
    (VG.Completed
       { blobs = []; finished = 1000; model = model1; location = loc1;
         created = 500 });
  VG.store svc "fresh_done"
    (VG.Completed
       { blobs = []; finished = 10000000; model = model1; location = loc1;
         created = 9000000 });
  VG.store svc "old_running" (running_rec ~created:1000 ());
  Sqlite_store.seed svc.VG.db "other:key" "{\"status\":\"running\"}";
  VG.tick svc (callbacks_of svc script) ~retry_delay_s:0.001
    (1000 + VG.deadline_ms + VG.retention_ms);
  out "tick_prune done";
  dump svc;
  (* one running, lease free *)
  seed_running svc "t1" (running_rec ~created:5000000 ());
  script.status := [ S_ok (VG.Status_running { pf with queue_position = Some 1.0 }) ];
  VG.tick svc (callbacks_of svc script) ~retry_delay_s:0.001 5001000;
  settle svc;
  out "tick_leading done";
  dump svc;
  (* lease held by another owner until later: no check *)
  Sqlite_store.seed svc.VG.db VG.leader_key
    "{\"owner\":\"someone-else\",\"until\":9999999}";
  script.status := [ S_ok (VG.Status_failed "should not run") ];
  VG.tick svc (callbacks_of svc script) ~retry_delay_s:0.001 5002000;
  settle svc;
  out "tick_not_leading done";
  out ("load_t1=" ^ record_s (VG.load svc "t1"));
  dump svc;
  (* lease expired: claim succeeds, check runs and finishes *)
  Sqlite_store.seed svc.VG.db VG.leader_key
    "{\"owner\":\"someone-else\",\"until\":5002000}";
  script.status := [ S_ok (VG.Status_failed "render exploded") ];
  VG.tick svc (callbacks_of svc script) ~retry_delay_s:0.001 5003000;
  settle svc;
  out "tick_lease_expired done";
  out ("load_t1_after=" ^ record_s (VG.load svc "t1"));
  dump svc

let () =
  out "== tick lease shapes";
  let svc = fresh_service () in
  let script = make_script () in
  seed_running svc "t1" (running_rec ~created:5000000 ());
  let attempt label lease_raw now =
    (match lease_raw with
    | Some raw -> Sqlite_store.seed svc.VG.db VG.leader_key raw
    | None -> Hashtbl.remove svc.VG.db.Sqlite_store.kv VG.leader_key);
    script.status := [ S_ok (VG.Status_running pf) ];
    VG.tick svc (callbacks_of svc script) ~retry_delay_s:0.001 now;
    settle svc;
    out ("tick_lease " ^ label ^ " done")
  in
  attempt "absent" None 5001000;
  attempt "own_lease"
    (Some
       (Printf.sprintf "{\"owner\":\"%s\",\"until\":9999999}" svc.VG.owner))
    5002000;
  attempt "until_string" (Some "{\"owner\":\"x\",\"until\":\"1\"}") 5003000;
  attempt "until_missing" (Some "{\"owner\":\"x\"}") 5004000;
  attempt "owner_missing_until_past" (Some "{\"until\":1}") 5005000;
  attempt "until_bool_true" (Some "{\"owner\":\"x\",\"until\":true}") 5006000;
  attempt "until_float_past" (Some "{\"owner\":\"x\",\"until\":5006500.5}") 5007000;
  attempt "lease_corrupt" (Some "{bad") 5008000;
  attempt "lease_array" (Some "[1,2]") 5009000;
  attempt "until_exact_now" (Some "{\"owner\":\"x\",\"until\":5010000}") 5010000;
  dump svc

let () =
  out "== tick checking guard";
  let svc = fresh_service () in
  let script = make_script () in
  seed_running svc "t1" (running_rec ~created:5000000 ());
  Hashtbl.replace svc.VG.checking "t1" ();
  script.status := [ S_ok (VG.Status_failed "should not run") ];
  VG.tick svc (callbacks_of svc script) ~retry_delay_s:0.001 5001000;
  Thread.delay 0.1;
  out "tick_already_checking done";
  out ("load_t1=" ^ record_s (VG.load svc "t1"));
  Hashtbl.remove svc.VG.checking "t1";
  script.status := [ S_raise ];
  VG.tick svc (callbacks_of svc script) ~retry_delay_s:0.001 5002000;
  settle svc;
  out "tick_check_raises done";
  out ("load_t1_after_raise=" ^ record_s (VG.load svc "t1"));
  dump svc

let () =
  out "== cancel";
  let svc = fresh_service () in
  let script = make_script () in
  out ("cancel_missing=" ^ b01 (VG.cancel svc (callbacks_of svc script) "ghost" 1001000));
  seed_running svc "x1" (running_rec ());
  Hashtbl.replace svc.VG.checking "x1" ();
  out ("cancel_running=" ^ b01 (VG.cancel svc (callbacks_of svc script) "x1" 1002000));
  wait_until "cancel_cb"
    (fun () ->
      List.exists
        (fun l -> String.length l >= 9 && String.sub l 0 9 = "cb_cancel")
        !(svc.VG.db.Sqlite_store.log));
  settle svc;
  out ("load_x1=" ^ record_s (VG.load svc "x1"));
  out ("cancel_again=" ^ b01 (VG.cancel svc (callbacks_of svc script) "x1" 1003000));
  VG.store svc "x2"
    (VG.Completed
       { blobs = []; finished = 1000000; model = model1; location = loc1;
         created = 900000 });
  out ("cancel_completed=" ^ b01 (VG.cancel svc (callbacks_of svc script) "x2" 1004000));
  seed_running svc "x3" (running_rec ~remote:"r-x3" ());
  script.cancel_raises := true;
  out ("cancel_raise=" ^ b01 (VG.cancel svc (callbacks_of svc script) "x3" 1005000));
  wait_until "cancel_raise_cb"
    (fun () ->
      List.length
        (List.filter
           (fun l -> String.length l >= 9 && String.sub l 0 9 = "cb_cancel")
           !(svc.VG.db.Sqlite_store.log))
      >= 2);
  settle svc;
  out ("load_x3=" ^ record_s (VG.load svc "x3"));
  dump svc

let () =
  out "== polling";
  let svc = fresh_service () in
  let script = make_script () in
  seed_running svc "p1" (running_rec ~created:5000000 ());
  script.status :=
    [
      S_ok (VG.Status_running { pf with queue_position = Some 3.0 });
      S_ok (VG.Status_running { pf with queue_position = Some 2.0 });
    ];
  let nows = ref [ 5001000; 5002000; 5003000 ] in
  let now_ms () =
    match !nows with
    | head :: rest ->
        nows := rest;
        head
    | [] -> 5009000
  in
  let scan_count () =
    List.length
      (List.filter
         (fun l -> String.length l >= 13 && String.sub l 0 13 = "kv_scan_all v")
         !(svc.VG.db.Sqlite_store.log))
  in
  VG.start_polling svc (callbacks_of svc script) ~retry_delay_s:0.001 ~now_ms;
  wait_until "poll_tick1" (fun () -> scan_count () >= 1);
  settle svc;
  Thread.delay 0.15;
  VG.wake svc;
  wait_until "poll_tick2" (fun () -> scan_count () >= 2);
  settle svc;
  VG.start_polling svc (callbacks_of svc script) ~retry_delay_s:0.001 ~now_ms;
  Thread.delay 0.15;
  out ("poll_scans=" ^ string_of_int (scan_count ()));
  dump svc

(* /cxu-web plugin backend surface (user 2026-12-28): cxu web
   front-end moved into ococ as an independent plugin; the
   backend is ococ itself (session/model/agent/fs/pty/event/
   config APIs already exist), no Bun/Node, no copied cxu
   server. This module is only the true-gap surface the web
   front-end needs that /api does not carry: relay store view
   (keys stripped), git status/diff, cxu-web settings, and
   serving the plugin's self-made front-end asset on the same
   serve port under /cxu-web. Gated by the plugin state file
   written by /cxu-web on|off; absent/off means 404, zero
   presence, and a corrupt enabled value leaves only
   status/settings reachable for repair. Auth is the serve
   auth (checked by caller for
   /cxu-web/api/*; the shell itself follows the original
   web-ui shape and is served before auth). *)

let config_dir () =
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  match env "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match env "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None -> (
          match env "HOME" with
          | Some home ->
              Filename.concat (Filename.concat home ".config") "opencode"
          | None -> ".config/opencode"))

let state_path () = Filename.concat (config_dir ()) "cxu-web.json"

let read_file path =
  try
    let ic = open_in_bin path in
    let len = in_channel_length ic in
    let buf = Bytes.create len in
    really_input ic buf 0 len;
    close_in ic;
    Some (Bytes.to_string buf)
  with _ -> None

let state () =
  match read_file (state_path ()) with
  | Some text -> (
      match Json.parse text with
      | Ok json -> json
      | Error _ -> Json.Object [])
  | None -> Json.Object []

let state_fields () =
  match state () with Json.Object fields -> fields | _ -> []

(* Settings field contract, shared by write validation and
   read-side cleanup: theme/lang/tab are short identifier
   strings, splitview/rightPanel/enabled booleans, port a
   TCP port number. Anything else is invalid and must never
   be persisted (scan 2026-12-29 P1: POST {"enabled":"yes"}
   used to persist verbatim and lock the whole web surface,
   settings route included, into 404). *)
let settings_field_names =
  [ "theme"; "lang"; "splitview"; "enabled"; "port"; "rightPanel";
    "tab" ]

let valid_settings_field name value =
  match (name, value) with
  | "enabled", Json.Bool _ -> true
  | ("splitview" | "rightPanel"), Json.Bool _ -> true
  | ("theme" | "lang" | "tab"), Json.String text ->
      String.length text <= 64
  | "port", value -> (
      match Json.as_int value with
      | Some port -> port >= 1 && port <= 65535
      | None -> false)
  | _ -> false

(* Only contract-valid fields survive a read, first occurrence
   wins (matching Json.find). A state file carrying bad types
   or oversized strings therefore reads back as defaults for
   those fields instead of echoing or re-persisting them. *)
let clean_settings fields =
  let rec go seen = function
    | [] -> []
    | (name, value) :: rest ->
        if List.mem name seen then go seen rest
        else if valid_settings_field name value then
          (name, value) :: go (name :: seen) rest
        else go (name :: seen) rest
  in
  go [] fields

(* `Off is a genuine off (enabled:false, or no enabled field
   at all: plugin not turned on) and keeps zero presence.
   `Corrupt is an enabled field of the wrong type already on
   disk (written before validation existed, or by hand): the
   surface stays gated, but status/settings remain reachable
   behind serve auth so the state can be repaired from the
   web side instead of only by editing the file or the TUI. *)
let enabled_state () =
  match Json.find "enabled" (state ()) with
  | Some (Json.Bool true) -> `On
  | Some (Json.Bool false) | None -> `Off
  | Some _ -> `Corrupt

let enabled () = enabled_state () = `On

(* One-time entry token written by /cxu-web on into the state
   file (0600, same trust as the config dir). The URL the
   plugin opens carries ?token=...; the serve shell route
   exchanges a valid token for the regular session cookie
   (Http_server), so the browser never needs the serve
   password the plugin-spawned serve generated into its log
   (user 2026-12-30: cxu-web opened to all-401 Disconnected).
   The token is NOT a settings field: settings_json never
   echoes it and a settings write preserves it on disk
   without returning it. Rotated on every /cxu-web on. *)
let token () =
  match Json.find "token" (state ()) with
  | Some (Json.String text) when String.length text >= 16 ->
      Some text
  | _ -> None

let token_ok candidate =
  enabled ()
  &&
  match token () with
  | Some expected -> Server_auth.ct_equal candidate expected
  | None -> false

let port () =
  match Json.find "port" (state ()) with
  | Some value when valid_settings_field "port" value ->
      Option.value (Json.as_int value) ~default:4096
  | _ -> 4096

(* Stage 2 (user 2026-12-30): the copied cxu front-end ships
   inside the cxu plugin package at plugins/cxu/web/assets/;
   the old self-made cxu-web plugin asset stays as fallback
   for installs that only carry that package. Serve prefers
   the new asset when both exist. *)
let asset_candidates () =
  match Sys.getenv_opt "CXU_WEB_ASSET" with
  | Some path when path <> "" -> [ path ]
  | _ ->
      [ Filename.concat (config_dir ())
          "plugins/cxu/web/assets/index.html";
        Filename.concat (config_dir ())
          "plugins/cxu-web/assets/index.html" ]

let asset_path () =
  match
    List.find_opt Sys.file_exists (asset_candidates ())
  with
  | Some path -> path
  | None -> List.hd (asset_candidates ())

(* The cxu front-end boot chain needs a session token even
   when the state file was enabled without /cxu-web on
   writing one (settings POST, hand edit). Generate and
   persist one (0600, other state fields preserved) so
   /api/session + WS ?token= have a stable credential for
   this enablement; /cxu-web on still rotates it. *)
let ensure_token () =
  match token () with
  | Some _ as existing -> existing
  | None ->
      if not (enabled ()) then None
      else
        let bytes = Bytes.create 24 in
        (try
           let ic = open_in_bin "/dev/urandom" in
           really_input ic bytes 0 24;
           close_in ic
         with _ ->
           Random.self_init ();
           for i = 0 to 23 do
             Bytes.set bytes i (Char.chr (Random.int 256))
           done);
        let hex = Buffer.create 48 in
        Bytes.iter
          (fun c -> Printf.bprintf hex "%02x" (Char.code c))
          bytes;
        let fresh = Buffer.contents hex in
        (try
           let dir = config_dir () in
           (try Unix.mkdir dir 0o755 with _ -> ());
           let fields =
             List.filter
               (fun (name, _) -> name <> "token")
               (state_fields ())
           in
           let oc = open_out_bin (state_path ()) in
           output_string oc
             (Json.to_string
                (Json.Object
                   (fields @ [ ("token", Json.String fresh) ])));
           close_out oc;
           (try Unix.chmod (state_path ()) 0o600 with _ -> ())
         with _ -> ());
        Some fresh

(* Strip secret-bearing fields recursively before the relay
   store leaves the process. Field names are normalized
   (lowercased, separators dropped) so apiKey / api_key /
   API-KEY and accessToken / access_token collapse to one
   spelling, then matched against exact credential names
   plus credential-shaped patterns (…token, …apiKey, …key,
   anything containing secret/password/credential/cookie/
   authorization). The old exact-name blacklist missed the
   OAuth fields the store really carries (auth.accessToken /
   refreshToken, client_secret, keyValue) and leaked them to
   anyone holding the serve password (scan 2026-12-29 P1).
   Known non-secret metadata that merely mentions a
   credential (keyMode, authType, credentialMode, maxTokens,
   sortKey, …) is excepted by exact name. Container fields
   that hold credentials wholesale (auth, credentials) are
   dropped entire: unknown subfields there are likelier
   secrets than display data, and the front-end reads none
   of them. *)
let normalize_field_name name =
  let buf = Buffer.create (String.length name) in
  String.iter
    (fun c ->
      let c = Char.lowercase_ascii c in
      if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') then
        Buffer.add_char buf c)
    name;
  Buffer.contents buf

let contains_sub haystack needle =
  let lh = String.length haystack and ln = String.length needle in
  let rec go i =
    i + ln <= lh && (String.sub haystack i ln = needle || go (i + 1))
  in
  ln > 0 && go 0

let ends_with text suffix =
  let lt = String.length text and ls = String.length suffix in
  lt >= ls && String.sub text (lt - ls) ls = suffix

let secret_field name =
  let n = normalize_field_name name in
  if
    List.mem n
      [ (* display metadata, not credentials *)
        "keymode"; "authtype"; "authmode"; "credentialmode";
        "credentialsource"; "credentialtype"; "haskey"; "keyset";
        "sortkey"; "cachekey"; "partitionkey"; "primarykey";
        "foreignkey"; "monkey" ]
  then false
  else if
    List.mem n
      [ "key"; "keys"; "apikey"; "apikeys"; "keyvalue"; "token";
        "tokens"; "tokenvalue"; "secret"; "secrets"; "password";
        "passwd"; "pwd"; "authorization"; "cookie"; "cookies";
        "setcookie"; "credential"; "credentials"; "auth";
        "authentication"; "bearer"; "jwt"; "sessionid" ]
  then true
  else
    contains_sub n "secret" || contains_sub n "password"
    || contains_sub n "passwd" || contains_sub n "privatekey"
    || contains_sub n "credential" || contains_sub n "authorization"
    || contains_sub n "cookie" || ends_with n "token"
    || ends_with n "apikey" || ends_with n "keyvalue"
    || (ends_with n "key" && String.length n > 3)
    || (String.length n >= 6 && String.sub n 0 6 = "bearer")

let rec sanitize = function
  | Json.Object fields ->
      let has_key =
        List.exists
          (fun (name, value) ->
            secret_field name
            &&
            match value with
            | Json.Null | Json.String "" | Json.Array []
            | Json.Object [] | Json.Bool false ->
                false
            | _ -> true)
          fields
      in
      let kept =
        List.filter_map
          (fun (name, value) ->
            if secret_field name then None
            else Some (name, sanitize value))
          fields
      in
      Json.Object
        (if has_key then
           ("hasKey", Json.Bool true)
           :: List.filter (fun (name, _) -> name <> "hasKey") kept
         else kept)
  | Json.Array items -> Json.Array (List.map sanitize items)
  | other -> other

let relay_json () =
  let path =
    match Sys.getenv_opt "CXU_STORE" with
    | Some p when p <> "" -> p
    | _ -> Filename.concat (config_dir ()) "cxu.json"
  in
  match read_file path with
  | Some text -> (
      match Json.parse text with
      | Ok json -> sanitize json
      | Error _ ->
          Json.Object [ ("error", Json.String "cxu store unreadable") ])
  | None ->
      Json.Object
        [ ("providers", Json.Array []);
          ("note", Json.String "no cxu relay store yet") ]

let run_capture argv =
  (* git capture: stdin devnull + credential prompts disabled,
     never prompt into the TUI tty *)
  try
    let out_r, out_w = Unix.pipe ~cloexec:true () in
    let devnull = Platform.Process.open_devnull [ Unix.O_RDONLY ] in
    let pid =
      Platform.Process.create_process_env argv.(0) argv
        (Platform.Process.noninteractive_env (Unix.environment ()))
        devnull out_w out_w
    in
    Unix.close devnull;
    Unix.close out_w;
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 4096 in
    let rec drain () =
      match Unix.read out_r chunk 0 4096 with
      | 0 -> ()
      | n -> Buffer.add_subbytes buf chunk 0 n; drain ()
    in
    drain ();
    Unix.close out_r;
    ignore (Unix.waitpid [] pid);
    Buffer.contents buf
  with _ -> ""

let git_json () =
  let status =
    run_capture [| "git"; "status"; "--porcelain=v1"; "-b" |]
  in
  let diff_stat = run_capture [| "git"; "diff"; "--stat" |] in
  let log =
    run_capture
      [| "git"; "log"; "--oneline"; "-20" |]
  in
  let lines = String.split_on_char '\n' status in
  let branch, files =
    List.fold_left
      (fun (branch, files) line ->
        if String.length line >= 3 && String.sub line 0 3 = "## " then
          (String.sub line 3 (String.length line - 3), files)
        else if String.length line >= 4 then
          ( branch,
            Json.Object
              [ ("status", Json.String (String.sub line 0 2));
                ( "path",
                  Json.String
                    (String.sub line 3 (String.length line - 3)) ) ]
            :: files )
        else (branch, files))
      ("", []) lines
  in
  Json.Object
    [ ("status", Json.String status);
      ("branch", Json.String branch);
      ("files", Json.Array (List.rev files));
      ("diffStat", Json.String diff_stat);
      ("log", Json.String log);
      ("cwd", Json.String (Sys.getcwd ())) ]

let git_diff () = run_capture [| "git"; "diff" |]

let settings_json () = Json.Object (clean_settings (state_fields ()))

(* Returns (status, json). The whole write is rejected with
   400, and nothing touches disk, when the body is not a JSON
   object or any known field carries the wrong type or an
   oversized string; unknown fields keep being dropped for
   front-end compatibility. The merge base is the cleaned
   current state, so a successful write also repairs a
   previously corrupt file instead of re-persisting its bad
   fields. *)
let save_settings body =
  let error status message =
    (status, Json.Object [ ("error", Json.String message) ])
  in
  match Json.parse body with
  | Error _ -> error 400 "settings body must be a JSON object"
  | Ok (Json.Object fields) -> (
      let incoming =
        List.filter
          (fun (name, _) -> List.mem name settings_field_names)
          fields
      in
      match
        List.find_opt
          (fun (name, value) -> not (valid_settings_field name value))
          incoming
      with
      | Some (name, _) ->
          error 400 ("invalid settings field: " ^ name)
      | None -> (
          let incoming = clean_settings incoming in
          let merged =
            Json.Object
              (List.filter
                 (fun (name, _) -> not (List.mem_assoc name incoming))
                 (clean_settings (state_fields ()))
              @ incoming)
          in
          try
            let dir = config_dir () in
            (try Unix.mkdir dir 0o755 with _ -> ());
            let on_disk =
              match (merged, token ()) with
              | Json.Object fields, Some token ->
                  Json.Object (fields @ [ ("token", Json.String token) ])
              | _ -> merged
            in
            let oc = open_out_bin (state_path ()) in
            output_string oc (Json.to_string on_disk);
            close_out oc;
            (try Unix.chmod (state_path ()) 0o600 with _ -> ());
            (200, merged)
          with exn -> error 500 (Printexc.to_string exn)))
  | Ok _ -> error 400 "settings body must be a JSON object"

(* Terminal image-paste / file-drop upload (cxu web F27).
   The existing /api/experimental/fs/write is not reusable
   here: it takes a client-chosen path (absolute allowed),
   has no size cap and no name sanitization, and would drop
   pasted files into the workspace. This route instead
   stores into a controlled per-user directory under the
   config dir (0700, files 0600), sanitizes the client name
   to a basename, caps the body, and returns the real path
   for the front-end to insert into the PTY. It rides the
   same gate as every /cxu-web/api/* route: plugin enabled
   plus serve auth checked by the caller; nothing is
   loosened. Cap matches the composer attachment cap. *)
let upload_max_bytes = 12 * 1024 * 1024

let upload_dir () =
  Filename.concat (config_dir ()) "cxu-web-uploads"

let sanitize_upload_name raw =
  (* basename across both separators, then keep only
     shell- and filesystem-safe bytes (UTF-8 bytes pass);
     anything else becomes '_'. Leading dots are dropped
     so uploads are never hidden dotfiles. *)
  let base =
    let rec last_sep i =
      if i < 0 then -1
      else if raw.[i] = '/' || raw.[i] = '\\' then i
      else last_sep (i - 1)
    in
    let i = last_sep (String.length raw - 1) in
    if i < 0 then raw
    else String.sub raw (i + 1) (String.length raw - i - 1)
  in
  let buf = Buffer.create (String.length base) in
  String.iter
    (fun c ->
      if
        (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c = '.' || c = '-' || c = '_'
        || Char.code c >= 0x80
      then Buffer.add_char buf c
      else Buffer.add_char buf '_')
    base;
  let name = Buffer.contents buf in
  let rec strip_dots i =
    if i < String.length name && name.[i] = '.' then strip_dots (i + 1)
    else i
  in
  let start = strip_dots 0 in
  let name =
    String.sub name start (String.length name - start)
  in
  let name = if name = "" then "file" else name in
  if String.length name <= 100 then name
  else
    (* cap length, keep a short extension when present *)
    let ext =
      match String.rindex_opt name '.' with
      | Some i when String.length name - i <= 11 ->
          String.sub name i (String.length name - i)
      | _ -> ""
    in
    String.sub name 0 (100 - String.length ext) ^ ext

let upload_counter = ref 0

(* Upload auto-cleanup. Pasted/dropped files are inserted
   into the PTY as paths, so they must outlive the upload
   request, but nothing else ever removes them: without
   cleanup the directory grows forever, including orphans
   from a multi-file batch that failed partway (the
   front-end inserts nothing then, and the server cannot
   know). Policy, enforced best-effort after every
   successful upload (no resident timer/process; capacity
   can only grow via uploads, and TTL leftovers are
   bounded by the capacity cap until the next upload):
   - TTL: regular files whose mtime is older than
     [upload_ttl_seconds] (7 days) are deleted;
   - capacity: while the directory's regular files total
     more than [upload_max_total_bytes] (256MiB) or number
     more than [upload_max_files] (512; tiny/empty uploads
     never reach the byte cap, so without a count cap they
     would pile up for the whole TTL and every cleanup
     scan would grow with them), the oldest (mtime, then
     name) are evicted first.
   Safety boundary: only regular files directly inside the
   upload directory are ever touched (lstat, never follow
   symlinks; subdirectories and other types are skipped
   and not counted). [keep] paths (the just-written upload
   whose path is about to be returned for PTY insertion)
   are never deleted, even if they alone exceed the cap.
   A file that vanished concurrently counts as deleted;
   any other failure leaves that file and never fails the
   upload. Returns how many files were removed. The
   thresholds and clock are parameters so tests can inject
   small limits and forged mtimes instead of waiting. *)
let upload_ttl_seconds = 7. *. 24. *. 3600.
let upload_max_total_bytes = 256 * 1024 * 1024
let upload_max_files = 512

let cleanup_uploads ?(dir = upload_dir ())
    ?(now = Unix.gettimeofday ())
    ?(ttl_seconds = upload_ttl_seconds)
    ?(max_total_bytes = upload_max_total_bytes)
    ?(max_files = upload_max_files) ?(keep = []) () =
  try
    let keep = List.map Filename.basename keep in
    let entries =
      Sys.readdir dir |> Array.to_list
      |> List.filter_map (fun name ->
             let path = Filename.concat dir name in
             match Unix.lstat path with
             | { Unix.st_kind = Unix.S_REG; st_mtime; st_size; _ }
               ->
                 Some (name, path, st_mtime, st_size)
             | _ -> None
             | exception _ -> None)
    in
    let removed = ref 0 in
    let try_remove path =
      match Sys.remove path with
      | () ->
          incr removed;
          true
      | exception Sys_error _ ->
          (* vanished concurrently: goal already met *)
          if (try ignore (Unix.lstat path); true with _ -> false)
          then false
          else (
            incr removed;
            true)
    in
    (* TTL pass *)
    let survivors =
      List.filter
        (fun (name, path, mtime, _size) ->
          List.mem name keep
          || now -. mtime <= ttl_seconds
          || not (try_remove path))
        entries
    in
    (* capacity pass, oldest first *)
    let total =
      List.fold_left (fun acc (_, _, _, size) -> acc + size) 0
        survivors
    in
    let oldest_first =
      List.sort
        (fun (n1, _, m1, _) (n2, _, m2, _) ->
          match compare m1 m2 with
          | 0 -> compare n1 n2
          | c -> c)
        survivors
    in
    ignore
      (List.fold_left
         (fun (total, count) (name, path, _mtime, size) ->
           if
             (total <= max_total_bytes && count <= max_files)
             || List.mem name keep
           then (total, count)
           else if try_remove path then (total - size, count - 1)
           else (total, count))
         (total, List.length survivors)
         oldest_first);
    !removed
  with _ -> 0

let store_upload ?ttl_seconds ?max_total_bytes ?max_files ?now
    ~name ~body () =
  if String.length body > upload_max_bytes then
    Error
      ( 413,
        Printf.sprintf "upload too large (max %d bytes)"
          upload_max_bytes )
  else
    try
      let dir = upload_dir () in
      (try Unix.mkdir (config_dir ()) 0o755 with _ -> ());
      (try Unix.mkdir dir 0o700 with _ -> ());
      let clean = sanitize_upload_name name in
      let rec attempt tries =
        incr upload_counter;
        let stamp =
          Printf.sprintf "%d-%d-%d"
            (int_of_float (Unix.gettimeofday () *. 1000.))
            (Unix.getpid ()) !upload_counter
        in
        let path =
          Filename.concat dir (stamp ^ "-" ^ clean)
        in
        match
          Unix.openfile path
            [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ]
            0o600
        with
        | fd ->
            let bytes = Bytes.of_string body in
            let rec write_all off =
              if off < Bytes.length bytes then
                let n =
                  Unix.write fd bytes off (Bytes.length bytes - off)
                in
                write_all (off + n)
            in
            (try write_all 0
             with exn ->
               Unix.close fd;
               (try Sys.remove path with _ -> ());
               raise exn);
            Unix.close fd;
            (* best-effort auto-cleanup; never deletes the
               file just written, never fails the upload *)
            ignore
              (cleanup_uploads ?ttl_seconds ?max_total_bytes
                 ?max_files ?now ~keep:[ path ] ());
            Ok path
        | exception Unix.Unix_error (Unix.EEXIST, _, _) ->
            if tries > 0 then attempt (tries - 1)
            else Error (500, "upload name collision")
      in
      attempt 8
    with exn -> Error (500, Printexc.to_string exn)

let upload_json ~query ~body =
  let name =
    Option.value (List.assoc_opt "name" query) ~default:"file"
  in
  match store_upload ~name ~body () with
  | Ok path ->
      ( 200,
        Json.Object
          [ ("path", Json.String path);
            ("name", Json.String (Filename.basename path));
            ("size", Json.Number (string_of_int (String.length body)))
          ] )
  | Error (status, msg) ->
      (status, Json.Object [ ("error", Json.String msg) ])

(* Host performance (user 2026-12-29, cxu F41/G11): cxu
   SystemMetrics shape; unavailable readings are null and
   the badge renders an em dash, never invented numbers.
   Sampling is cached at 1Hz in Host_metrics. *)
let system_metrics_json () =
  let m = Host_metrics.sample () in
  let num = function
    | Some value ->
        Json.Number (Printf.sprintf "%.1f" value)
    | None -> Json.Null
  in
  let bytes = function
    | Some value ->
        Json.Number (Printf.sprintf "%.0f" value)
    | None -> Json.Null
  in
  let round1 = function
    | Some value ->
        Json.Number
          (Printf.sprintf "%.1f"
             (Float.round (value *. 10.) /. 10.))
    | None -> Json.Null
  in
  let load =
    match m.load_avg with
    | Some (a, b, c) ->
        Json.Array
          [ Json.Number (Printf.sprintf "%.2f" a);
            Json.Number (Printf.sprintf "%.2f" b);
            Json.Number (Printf.sprintf "%.2f" c) ]
    | None -> Json.Null
  in
  Json.Object
    [ ("timestamp", Json.Number (Printf.sprintf "%.0f" m.timestamp_ms));
      ( "cpu",
        Json.Object
          [ ("usagePercent", round1 m.cpu_percent);
            ( "cores",
              match m.cores with
              | Some n -> Json.Number (string_of_int n)
              | None -> Json.Null );
            ( "model",
              match m.cpu_model with
              | Some model -> Json.String model
              | None -> Json.Null );
            ("loadAvg", load) ] );
      ( "memory",
        Json.Object
          [ ("totalBytes", bytes m.mem_total);
            ("freeBytes", bytes m.mem_free);
            ("usedBytes", bytes m.mem_used);
            ("usagePercent", round1 m.mem_percent);
            ("swapTotalBytes", bytes m.swap_total);
            ("swapUsedBytes", bytes m.swap_used);
            ( "swapUsagePercent",
              match (m.swap_used, m.swap_total) with
              | Some used, Some total when total > 0. ->
                  round1 (Some (used /. total *. 100.))
              | _ -> Json.Null ) ] );
      ( "disk",
        Json.Object
          [ ("totalBytes", bytes m.disk_total);
            ("freeBytes", bytes m.disk_free);
            ("usedBytes", bytes m.disk_used);
            ("usagePercent", round1 m.disk_percent);
            ("mountPoint", Json.String m.disk_mount) ] );
      ( "host",
        Json.Object
          [ ( "hostname",
              match m.hostname with
              | Some name -> Json.String name
              | None -> Json.Null );
            ("platform", Json.String m.platform);
            ("arch", Json.String m.arch);
            ("uptimeSec", num m.uptime_sec) ] );
      ( "application",
        Json.Object
          [ ("cpuUsagePercent", round1 m.app_cpu_percent);
            ("memoryBytes", bytes m.app_rss);
            ("processCount", Json.Number "1");
            ("includesCodexCli", Json.Bool false) ] ) ]

(* --- cxu front-end adapter stores (stage 2) ---
   The copied cxu front-end persists UI preferences and
   per-thread runtime selections server-side
   (GET|PATCH /api/preferences, GET|PUT|PATCH
   /api/thread-runtime). Adapter-owned files beside the
   state file, 0600; never ococ config. Preferences PATCH
   is the original's shallow merge of the snapshot object. *)
let adapter_store_path name = Filename.concat (config_dir ()) name

let read_adapter_store name =
  match read_file (adapter_store_path name) with
  | Some text -> (
      match Json.parse text with
      | Ok (Json.Object _ as json) -> json
      | _ -> Json.Object [])
  | None -> Json.Object []

let write_adapter_store name json =
  try
    let dir = config_dir () in
    (try Unix.mkdir dir 0o755 with _ -> ());
    let path = adapter_store_path name in
    let oc = open_out_bin path in
    output_string oc (Json.to_string json);
    close_out oc;
    (try Unix.chmod path 0o600 with _ -> ());
    true
  with _ -> false

let preferences_json () =
  read_adapter_store "cxu-web-preferences.json"

let patch_preferences body =
  match Json.parse body with
  | Ok (Json.Object incoming) ->
      let current =
        match preferences_json () with
        | Json.Object fields -> fields
        | _ -> []
      in
      let merged =
        Json.Object
          (List.filter
             (fun (name, _) -> not (List.mem_assoc name incoming))
             current
          @ incoming)
      in
      ignore
        (write_adapter_store "cxu-web-preferences.json" merged);
      (200, merged)
  | _ ->
      ( 400,
        Json.Object
          [ ("error", Json.String "preferences body must be a JSON object") ] )

let thread_runtime_store () =
  read_adapter_store "cxu-web-thread-runtime.json"

let thread_runtime_get thread_id =
  Json.find thread_id (thread_runtime_store ())

(* PUT is on the send critical path: it must succeed and
   echo the stored selection with createdAt/updatedAt
   (seconds, cxu shape). PATCH merges the cwd fields into
   the existing entry (or a fresh one). *)
let thread_runtime_put ~merge body =
  match Json.parse body with
  | Ok (Json.Object fields) -> (
      match Json.find "threadId" (Json.Object fields) with
      | Some (Json.String thread_id) when thread_id <> "" ->
          let now =
            Json.Number
              (Printf.sprintf "%.0f" (Unix.gettimeofday ()))
          in
          let existing =
            match thread_runtime_get thread_id with
            | Some (Json.Object fields) -> fields
            | _ -> []
          in
          let base = if merge then existing else [] in
          let merged =
            List.filter
              (fun (name, _) -> not (List.mem_assoc name fields))
              base
            @ fields
          in
          let created =
            match List.assoc_opt "createdAt" existing with
            | Some value -> value
            | None -> now
          in
          let entry =
            Json.Object
              (List.filter
                 (fun (name, _) ->
                   name <> "createdAt" && name <> "updatedAt")
                 merged
              @ [ ("createdAt", created); ("updatedAt", now) ])
          in
          let store_fields =
            match thread_runtime_store () with
            | Json.Object fields -> fields
            | _ -> []
          in
          ignore
            (write_adapter_store "cxu-web-thread-runtime.json"
               (Json.Object
                  (List.filter
                     (fun (name, _) -> name <> thread_id)
                     store_fields
                  @ [ (thread_id, entry) ])));
          (200, entry)
      | _ ->
          ( 400,
            Json.Object
              [ ("error", Json.String "threadId is required") ] ))
  | _ ->
      ( 400,
        Json.Object
          [ ("error", Json.String "thread-runtime body must be a JSON object") ] )

(* GET /api/providers projection: the sanitized relay store
   already carries the cxu ProviderConfig shape (the cxu
   plugin store is the same store the original web UI
   edits), minus credential fields the sanitizer stripped.
   Fill the fields the front-end types require so a store
   written by older plugin versions still boots:
   keys:[] (never real keys), nativeModels/modelAliases,
   createdAt/updatedAt, group keys:[]/groupRatio. *)
let providers_json () =
  let ensure fields defaults =
    fields
    @ List.filter
        (fun (name, _) -> not (List.mem_assoc name fields))
        defaults
  in
  let project_group = function
    | Json.Object fields ->
        Json.Object
          (ensure fields
             [ ("keys", Json.Array []);
               ("groupRatio", Json.Number "1");
               ("models", Json.Array []) ])
    | other -> other
  in
  let project_provider = function
    | Json.Object fields ->
        let fields =
          List.map
            (fun (name, value) ->
              if name = "groups" then
                match value with
                | Json.Array groups ->
                    (name, Json.Array (List.map project_group groups))
                | _ -> (name, Json.Array [])
              else (name, value))
            fields
        in
        Json.Object
          (ensure fields
             [ ("kind", Json.String "responsesRelay");
               ("nativeModels", Json.Array []);
               ("modelAliases", Json.Array []);
               ("groups", Json.Array []);
               ("createdAt", Json.Number "0");
               ("updatedAt", Json.Number "0") ])
    | other -> other
  in
  match Json.find "providers" (relay_json ()) with
  | Some (Json.Array providers) ->
      Json.Array (List.map project_provider providers)
  | _ -> Json.Array []

(* Internal build identity for stale-serve detection (user
   2026-12-30: upgraded to 0.1.239 but /cxu-web on reused the
   pre-upgrade serve on the port, so the browser kept hitting
   the old build's .map boot crash). The plugin compares
   version + front-end asset digest against the installed
   binary/plugin and restarts a mismatched serve instead of
   reusing it. Bump with lib/cli.ml + lib/tui_app.ml. *)
let internal_version = "0.1.245"

let build_digest () =
  try Digest.to_hex (Digest.file (asset_path ())) with _ -> ""

let status_json ~enabled ~recovery =
  Json.Object
    [ ("enabled", Json.Bool enabled);
      ("port", Json.Number (string_of_int (port ())));
      ("recovery", Json.Bool recovery);
      ("version", Json.String internal_version);
      ("build", Json.String (build_digest ()));
      ( "webContainer",
        Json.Bool (Image_web_preview.is_web_container ()) ) ]

(* Returns (status, content_type, body). Caller checks serve
   auth for api paths before calling. Off is zero presence
   (None everywhere, settings included: re-enabling is the
   TUI's /cxu-web on). A corrupt enabled value keeps the
   shell and every other api gated, but status/settings stay
   reachable so the state can be repaired over the web. *)
let handle ~method_ ~path ~query ~body =
  match enabled_state () with
  | `Off -> None
  | `Corrupt ->
      if path = "/cxu-web/api/status" && method_ = "GET" then
        Some
          ( 200,
            "application/json",
            Json.to_string (status_json ~enabled:false ~recovery:true)
          )
      else if path = "/cxu-web/api/settings" && method_ = "GET" then
        Some (200, "application/json", Json.to_string (settings_json ()))
      else if path = "/cxu-web/api/settings" && method_ = "POST" then
        let status, json = save_settings body in
        Some (status, "application/json", Json.to_string json)
      else None
  | `On ->
  if path = "/cxu-web" || path = "/cxu-web/" then
    match read_file (asset_path ()) with
    | Some html -> Some (200, "text/html; charset=utf-8", html)
    | None ->
        Some
          ( 404,
            "text/plain; charset=utf-8",
            "cxu-web front-end asset not installed: install \
             cxu-plugin-*.tgz into \
             ~/.config/opencode/plugins/cxu (web/assets/index.html)" )
  else if path = "/cxu-web/api/relay" && method_ = "GET" then
    Some (200, "application/json", Json.to_string (relay_json ()))
  else if path = "/cxu-web/api/git/status" && method_ = "GET" then
    Some (200, "application/json", Json.to_string (git_json ()))
  else if path = "/cxu-web/api/git/diff" && method_ = "GET" then
    Some (200, "text/plain; charset=utf-8", git_diff ())
  else if path = "/cxu-web/api/settings" && method_ = "GET" then
    Some (200, "application/json", Json.to_string (settings_json ()))
  else if path = "/cxu-web/api/settings" && method_ = "POST" then
    let status, json = save_settings body in
    Some (status, "application/json", Json.to_string json)
  else if path = "/cxu-web/api/terminal/upload" && method_ = "POST"
  then
    let status, json = upload_json ~query ~body in
    Some (status, "application/json", Json.to_string json)
  else if path = "/cxu-web/api/system/metrics" && method_ = "GET"
  then
    Some
      ( 200,
        "application/json",
        Json.to_string (system_metrics_json ()) )
  else if path = "/cxu-web/api/status" && method_ = "GET" then
    Some
      ( 200,
        "application/json",
        Json.to_string (status_json ~enabled:true ~recovery:false) )
  else None

let is_api_path path =
  let prefix = "/cxu-web/api/" in
  String.length path >= String.length prefix
  && String.sub path 0 (String.length prefix) = prefix

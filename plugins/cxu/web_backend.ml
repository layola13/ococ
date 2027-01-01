(* cxu web back-end surface (user 2026-12-28 front-end,
   2027-01-01 back-end into the cxu plugin package): this
   module runs in the plugin's own web process
   (web_main.ml), no Bun/Node, no copied cxu server. It is
   the true-gap surface the web front-end needs that the
   host /api does not carry: relay store view (keys
   stripped), git status/diff, cxu-web settings, gateway
   stats, and serving the copied front-end asset under
   /cxu-web. Gated by the plugin state file written by
   /cxu-web on|off; absent/off means the process exits and
   the core proxy has no upstream (404, zero presence), and
   a corrupt enabled value leaves only status/settings
   reachable for repair. Serve auth is checked by the core
   proxy for /cxu-web/api/* before forwarding; the shell
   itself follows the original web-ui shape. Host-owned
   logic (token prices, host metrics) is queried through
   Web_host, never copied. *)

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

(* Constant-time compare (plugin-local copy of the host
   Server_auth.ct_equal caliber; the entry token check must
   not leak timing). *)
let ct_equal a b =
  let la = String.length a and lb = String.length b in
  let diff = ref (la lxor lb) in
  for i = 0 to max la lb - 1 do
    let ca = if i < la then Char.code a.[i] else 0 in
    let cb = if i < lb then Char.code b.[i] else 0 in
    diff := !diff lor (ca lxor cb)
  done;
  !diff = 0

let token_ok candidate =
  enabled ()
  &&
  match token () with
  | Some expected -> ct_equal candidate expected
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
      [ Filename.concat (Filename.dirname Sys.executable_name)
          "web/assets/index.html";
        Filename.concat (config_dir ())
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
    let devnull =
      Unix.openfile
        (if Sys.os_type = "Win32" then "NUL" else "/dev/null")
        [ Unix.O_RDONLY ] 0
    in
    (* noninteractive env (plugin-local minimal copy of the
       host Platform.Process.noninteractive_env caliber):
       credential prompts must never reach a tty *)
    let forced = [ "GIT_TERMINAL_PROMPT"; "GCM_INTERACTIVE" ] in
    let env =
      Unix.environment () |> Array.to_list
      |> List.filter (fun entry ->
             match String.index_opt entry '=' with
             | Some i ->
                 not (List.mem (String.sub entry 0 i) forced)
             | None -> true)
      |> fun entries ->
      Array.of_list
        (entries
        @ [ "GIT_TERMINAL_PROMPT=0"; "GCM_INTERACTIVE=never" ])
    in
    let pid =
      Unix.create_process_env argv.(0) argv env devnull out_w out_w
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
   loosened. Cap matches the front-end terminal attachment
   cap (terminalImagePaste MAX_BYTES, 20 MiB); the composer
   sends the same route with no smaller client cap. *)
let upload_max_bytes = 20 * 1024 * 1024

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

(* Composer / side-chat / terminal attachment upload: the
   copied front-end posts multipart/form-data to
   /api/attachments/upload (Composer uploadAttachmentFile,
   useSideChatTabs, terminalImagePaste uploadTerminalFile)
   with a "file" part and an optional "cwd" field, and
   expects {path, mediaType, size}. Only the disk path
   travels onward (localImage/mention in turn/start, or a
   bracketed-paste path into the PTY); bytes are never
   inlined into history. The cwd field is accepted and
   ignored for storage: files land in the controlled
   upload dir above, never at a client-chosen path. *)
let media_type_of_name name =
  let lower = String.lowercase_ascii name in
  let ends suffix =
    String.length lower >= String.length suffix
    && String.sub lower
         (String.length lower - String.length suffix)
         (String.length suffix)
       = suffix
  in
  if ends ".png" then "image/png"
  else if ends ".jpg" || ends ".jpeg" then "image/jpeg"
  else if ends ".gif" then "image/gif"
  else if ends ".webp" then "image/webp"
  else if ends ".svg" then "image/svg+xml"
  else if ends ".bmp" then "image/bmp"
  else if ends ".pdf" then "application/pdf"
  else if ends ".txt" || ends ".md" || ends ".log" then
    "text/plain"
  else if ends ".json" then "application/json"
  else "application/octet-stream"

(* Minimal multipart/form-data reader: enough for the
   browser FormData shape (one file part plus text fields).
   Returns (filename, part content-type, bytes) for the
   "file" part. The boundary is taken from the request
   content-type; part bodies are taken verbatim up to the
   CRLF that precedes the next boundary, so binary payloads
   round-trip. *)
let multipart_file_part ~content_type ~body =
  let boundary =
    let marker = "boundary=" in
    let rec find i =
      if i + String.length marker > String.length content_type
      then None
      else if
        String.sub content_type i (String.length marker) = marker
      then
        let rest =
          String.sub content_type (i + String.length marker)
            (String.length content_type - i
           - String.length marker)
        in
        let rest =
          match String.index_opt rest ';' with
          | Some j -> String.sub rest 0 j
          | None -> rest
        in
        let rest = String.trim rest in
        let rest =
          if
            String.length rest >= 2
            && rest.[0] = '"'
            && rest.[String.length rest - 1] = '"'
          then String.sub rest 1 (String.length rest - 2)
          else rest
        in
        if rest = "" then None else Some rest
      else find (i + 1)
    in
    find 0
  in
  match boundary with
  | None -> Error "missing multipart boundary"
  | Some boundary ->
      let delimiter = "--" ^ boundary in
      let find_from needle start =
        let ln = String.length needle and lb = String.length body in
        let rec go i =
          if i + ln > lb then None
          else if String.sub body i ln = needle then Some i
          else go (i + 1)
        in
        go start
      in
      let header_value headers name =
        (* headers are CRLF lines, names case-insensitive *)
        let lower = String.lowercase_ascii headers in
        let needle = "\r\n" ^ name ^ ":" in
        let rec search text needle start =
          let ln = String.length needle in
          if start + ln > String.length text then None
          else if String.sub text start ln = needle then
            Some (start + ln)
          else search text needle (start + 1)
        in
        match search lower needle 0 with
        | Some i ->
            let stop =
              match search headers "\r\n" i with
              | Some j -> j
              | None -> String.length headers
            in
            Some (String.trim (String.sub headers i (stop - i)))
        | None ->
            if
              String.length lower >= String.length name + 1
              && String.sub lower 0 (String.length name + 1)
                 = name ^ ":"
            then
              let i = String.length name + 1 in
              let stop =
                match search headers "\r\n" i with
                | Some j -> j
                | None -> String.length headers
              in
              Some (String.trim (String.sub headers i (stop - i)))
            else None
      in
      let disposition_param disposition key =
        (* name="file" / filename="a.png" (browser-escaped
           quotes inside filenames are not unescaped; the
           stored name is sanitized anyway) *)
        let needle = key ^ "=\"" in
        let rec search start =
          if start + String.length needle > String.length disposition
          then None
          else if
            String.sub disposition start (String.length needle)
            = needle
          then
            let value_start = start + String.length needle in
            match
              String.index_from_opt disposition value_start '"'
            with
            | Some stop ->
                Some
                  (String.sub disposition value_start
                     (stop - value_start))
            | None -> None
          else search (start + 1)
        in
        search 0
      in
      let rec parts pos =
        match find_from delimiter pos with
        | None -> Error "no file part in upload"
        | Some at ->
            let after = at + String.length delimiter in
            if
              after + 1 < String.length body
              && String.sub body after 2 = "--"
            then Error "no file part in upload"
            else
              (* skip the CRLF (or LF) ending the delimiter line *)
              let start =
                if
                  after + 1 < String.length body
                  && String.sub body after 2 = "\r\n"
                then after + 2
                else if
                  after < String.length body && body.[after] = '\n'
                then after + 1
                else after
              in
              (match find_from "\r\n\r\n" start with
               | None -> Error "malformed multipart part"
               | Some header_end ->
                   let headers =
                     String.sub body start (header_end - start)
                   in
                   let data_start = header_end + 4 in
                   (match find_from ("\r\n" ^ delimiter) data_start with
                    | None -> Error "malformed multipart part"
                    | Some data_end ->
                        let disposition =
                          Option.value
                            (header_value headers
                               "content-disposition")
                            ~default:""
                        in
                        if
                          disposition_param disposition "name"
                          = Some "file"
                        then
                          let filename =
                            Option.value
                              (disposition_param disposition
                                 "filename")
                              ~default:"file"
                          in
                          let part_type =
                            Option.value
                              (header_value headers "content-type")
                              ~default:""
                          in
                          Ok
                            ( filename,
                              part_type,
                              String.sub body data_start
                                (data_end - data_start) )
                        else parts data_end))
      in
      parts 0

let attachments_upload_json ~content_type ~body =
  if String.length body > upload_max_bytes + 65536 then
    ( 413,
      Json.Object
        [ ( "error",
            Json.String
              (Printf.sprintf
                 "upload too large (max %d bytes)"
                 upload_max_bytes) ) ] )
  else
    match multipart_file_part ~content_type ~body with
    | Error message ->
        (400, Json.Object [ ("error", Json.String message) ])
    | Ok (filename, part_type, bytes) -> (
        match store_upload ~name:filename ~body:bytes () with
        | Ok path ->
            let media_type =
              if part_type <> "" then part_type
              else media_type_of_name filename
            in
            ( 200,
              Json.Object
                [ ("path", Json.String path);
                  ("name", Json.String (Filename.basename path));
                  ("mediaType", Json.String media_type);
                  ( "size",
                    Json.Number
                      (string_of_int (String.length bytes)) ) ] )
        | Error (status, msg) ->
            (status, Json.Object [ ("error", Json.String msg) ]))

(* Host performance (user 2026-12-29, cxu F41/G11): cxu
   SystemMetrics shape; unavailable readings are null and
   the badge renders an em dash, never invented numbers.
   Sampling is host-side (1Hz cache) and read through the
   generic plugin-web host-metrics query. *)
let system_metrics_json () =
  let m = Web_host.sample_host_metrics () in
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

(* Composer entries (user 2027-01-01): ococ features that
   already exist in the TUI get a composer position in
   cxu-web. Toggles read/write the same stores the TUI
   uses (global memory -> experimental.home_memory in
   opencode.json, the /memory persistence; savm-safe ->
   savm-safe.json enabled, categories preserved).
   Per-session non-persistent features (priten auto
   follow-up, cxu-save) cannot be truthfully toggled
   from here, so they are command entries that insert
   the slash template instead of faking a switch. *)
let read_json_object_file path =
  match read_file path with
  | Some text -> (
      match Json.parse text with
      | Ok (Json.Object _ as json) -> json
      | _ -> Json.Object [])
  | None -> Json.Object []

let write_json_object_file path json =
  try
    let dir = Filename.dirname path in
    (try Unix.mkdir dir 0o755 with _ -> ());
    let tmp = path ^ ".tmp" in
    let oc = open_out_bin tmp in
    output_string oc (Json.to_string_pretty json);
    output_string oc "\n";
    close_out oc;
    (try Unix.chmod tmp 0o600 with _ -> ());
    Unix.rename tmp path;
    true
  with _ -> false

let json_set_field name value = function
  | Json.Object fields ->
      Json.Object
        (List.filter (fun (key, _) -> key <> name) fields
        @ [ (name, value) ])
  | other -> other

let global_config_path () =
  Filename.concat (config_dir ()) "opencode.json"

let memory_enabled () =
  match
    Json.find "experimental"
      (read_json_object_file (global_config_path ()))
  with
  | Some experimental -> (
      match Json.find "home_memory" experimental with
      | Some (Json.Bool value) -> value
      | _ -> false)
  | None -> false

let savm_safe_path () =
  match Sys.getenv_opt "SAVM_SAFE_CONFIG" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "savm-safe.json"

let savm_safe_enabled () =
  match Json.find "enabled" (read_json_object_file (savm_safe_path ())) with
  | Some (Json.Bool value) -> value
  | _ -> false

let composer_entry ~id ~label ~detail ~kind ~command ~enabled =
  Json.Object
    [ ("id", Json.String id);
      ("label", Json.String label);
      ("detail", Json.String detail);
      ("kind", Json.String kind);
      ("command", Json.String command);
      ( "enabled",
        match enabled with
        | Some value -> Json.Bool value
        | None -> Json.Null ) ]

let composer_entries_json () =
  Json.Object
    [ ( "entries",
        Json.Array
          [ composer_entry ~id:"memory" ~label:"全局记忆"
              ~detail:"/memory · home-memory，跨会话保存的记忆"
              ~kind:"toggle" ~command:"/memory"
              ~enabled:(Some (memory_enabled ()));
            composer_entry ~id:"savm-safe" ~label:"savm-safe"
              ~detail:"/savm-safe · 危险操作拦截盾"
              ~kind:"toggle" ~command:"/savm-safe"
              ~enabled:(Some (savm_safe_enabled ()));
            composer_entry ~id:"priten" ~label:"priten 自动追问"
              ~detail:"/priten-rule · 每 N 轮自动追问（本会话，不持久化）"
              ~kind:"command" ~command:"/priten-rule "
              ~enabled:None;
            composer_entry ~id:"cxu-save" ~label:"cxu 省钱压缩"
              ~detail:"/cxu-save · 压缩用便宜模型（本会话，默认关）"
              ~kind:"command" ~command:"/cxu-save "
              ~enabled:None;
            composer_entry ~id:"swarm" ~label:"swarm"
              ~detail:"/swarm · 多模型并行子任务"
              ~kind:"command" ~command:"/swarm "
              ~enabled:None;
            composer_entry ~id:"icon-mean" ~label:"图标含义"
              ~detail:"/icon-mean · 信息条图标说明"
              ~kind:"info" ~command:"/icon-mean" ~enabled:None ] );
      ( "icons",
        Json.Array
          (List.map
             (fun (icon, name, meaning, command) ->
               Json.Object
                 [ ("icon", Json.String icon);
                   ("name", Json.String name);
                   ("meaning", Json.String meaning);
                   ("command", Json.String command) ])
             [ ("🧠", "memory",
                "Global memory is on; answers can use saved memory",
                "/memory on|off|status");
               ("🛠", "savmtool", "savmtool AST tools available",
                "/savmtool");
               ("P", "priten",
                "priten auto follow-up is on for this session",
                "/priten-rule");
               ("🐝", "swarm", "swarm coordinator session",
                "/swarm");
               ("ctrl+p", "commands", "Open the command palette",
                "ctrl+p");
               ("shift+tab", "agents", "Cycle the active agent",
                "shift+tab") ]) ) ]

let composer_entry_set body =
  let error message =
    ( 400,
      Json.Object [ ("error", Json.String message) ] )
  in
  match Json.parse body with
  | Ok json -> (
      let id =
        match Json.find "id" json with
        | Some (Json.String value) -> value
        | _ -> ""
      in
      let enabled =
        match Json.find "enabled" json with
        | Some (Json.Bool value) -> Some value
        | _ -> None
      in
      match (id, enabled) with
      | "memory", Some value ->
          let config = read_json_object_file (global_config_path ()) in
          let experimental =
            match Json.find "experimental" config with
            | Some (Json.Object _ as obj) -> obj
            | _ -> Json.Object []
          in
          let updated =
            json_set_field "experimental"
              (json_set_field "home_memory" (Json.Bool value)
                 experimental)
              config
          in
          if write_json_object_file (global_config_path ()) updated
          then (200, composer_entries_json ())
          else error "failed to write global config"
      | "savm-safe", Some value ->
          let config = read_json_object_file (savm_safe_path ()) in
          let updated =
            json_set_field "enabled" (Json.Bool value) config
          in
          if write_json_object_file (savm_safe_path ()) updated
          then (200, composer_entries_json ())
          else error "failed to write savm-safe config"
      | _ ->
          error
            "composer entry is not a toggle or enabled is missing")
  | Error _ -> error "composer entry body must be JSON"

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

(* Raw-store projection with masked key preview; defined
   after the store layer below via providers_json_public. *)

(* Internal build identity for stale-serve detection (user
   2026-12-30: upgraded to 0.1.239 but /cxu-web on reused the
   pre-upgrade serve on the port, so the browser kept hitting
   the old build's .map boot crash). The plugin compares
   version + front-end asset digest against the installed
   binary/plugin and restarts a mismatched serve instead of
   reusing it. Bump with lib/cli.ml + lib/tui_app.ml. *)

(* --- relay store: the SAME cxu.json the TUI /cxu-replay
   panel edits (user 2026-12-31: web Relay page showed
   All 0 while TUI had relays configured -- the list route
   was a panel stub). Every web relay surface reads/writes
   this store; mutations then run the cxu plugin's own
   sync so /model hot-loads exactly like a TUI edit.
   Keys never leave in list projections: masked
   apiKeyPreview (original previewSecret caliber) +
   hasKey only. Provider details, relay-config/backup
   export are the original admin includesSecrets
   surfaces, token-gated upstream. *)

let store_path () =
  match Sys.getenv_opt "CXU_STORE" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "cxu.json"

(* mtime/size cache: every relay/providers list request
   re-read and re-parsed cxu.json (user 2026-12-31 list
   loading slow); writes go through write_store and change
   the stamp, same pattern as Web_price.load_cached *)
let store_cache : (string * float * int * (string * Json.t) list) option ref =
  ref None

let store_fields () =
  let path = store_path () in
  let stamp =
    try
      let stat = Unix.stat path in
      Some (stat.Unix.st_mtime, stat.Unix.st_size)
    with _ -> None
  in
  match (stamp, !store_cache) with
  | Some (mtime, size), Some (cached_path, cached_mtime, cached_size, fields)
    when cached_path = path && cached_mtime = mtime
         && cached_size = size ->
      fields
  | _ ->
      let fields =
        match read_file path with
        | Some text -> (
            match Json.parse text with
            | Ok (Json.Object fields) -> fields
            | _ -> [])
        | None -> []
      in
      store_cache :=
        Option.map (fun (mtime, size) -> (path, mtime, size, fields)) stamp;
      fields

let store_providers () =
  match List.assoc_opt "providers" (store_fields ()) with
  | Some (Json.Array providers) -> providers
  | _ -> []

let write_store providers =
  let fields =
    List.filter (fun (name, _) -> name <> "providers") (store_fields ())
    @ [ ("providers", Json.Array providers) ]
  in
  let path = store_path () in
  let dir = Filename.dirname path in
  (try Unix.mkdir dir 0o755 with _ -> ());
  let tmp = path ^ ".tmp" in
  let oc = open_out_bin tmp in
  output_string oc (Json.to_string_pretty (Json.Object fields));
  output_string oc "\n";
  close_out oc;
  (try Unix.chmod tmp 0o600 with _ -> ());
  Unix.rename tmp path

let fld name json =
  match Json.find name json with
  | Some (Json.String value) -> Some value
  | _ -> None

let fld_default name default json =
  Option.value (fld name json) ~default

let fld_arr name json =
  match Json.find name json with
  | Some (Json.Array items) -> items
  | _ -> []

let set_fld name value = function
  | Json.Object fields ->
      Json.Object
        (List.filter (fun (key, _) -> key <> name) fields
        @ [ (name, value) ])
  | other -> other

let remove_fld name = function
  | Json.Object fields ->
      Json.Object (List.filter (fun (key, _) -> key <> name) fields)
  | other -> other

let now_ms () = Unix.gettimeofday () *. 1000.

let preview_secret secret =
  let len = String.length secret in
  if len <= 8 then "********"
  else
    String.sub secret 0 4 ^ "..." ^ String.sub secret (len - 4) 4

let provider_first_key provider =
  let direct = String.trim (fld_default "apiKey" "" provider) in
  if direct <> "" then Some direct
  else
    fld_arr "groups" provider
    |> List.find_map (fun group ->
           fld_arr "keys" group
           |> List.find_map (function
                | Json.String key when String.trim key <> "" ->
                    Some (String.trim key)
                | _ -> None))

let project_provider_public provider =
  let preview =
    match provider_first_key provider with
    | Some key -> Some (preview_secret key)
    | None -> fld "apiKeyPreview" provider
  in
  match sanitize provider with
  | Json.Object fields ->
      let groups =
        match List.assoc_opt "groups" fields with
        | Some (Json.Array groups) ->
            Json.Array
              (List.map
                 (fun group ->
                   match group with
                   | Json.Object group_fields ->
                       Json.Object
                         (group_fields
                         @ List.filter
                             (fun (name, _) ->
                               not (List.mem_assoc name group_fields))
                             [ ("keys", Json.Array []);
                               ("groupRatio", Json.Number "1");
                               ("models", Json.Array []) ])
                   | other -> other)
                 groups)
        | _ -> Json.Array []
      in
      let fields =
        List.filter
          (fun (name, _) -> name <> "groups" && name <> "apiKeyPreview")
          fields
        @ [ ("groups", groups) ]
        @ (match preview with
           | Some preview ->
               [ ("apiKeyPreview", Json.String preview) ]
           | None -> [])
      in
      Json.Object
        (fields
        @ List.filter
            (fun (name, _) -> not (List.mem_assoc name fields))
            [ ("kind", Json.String "responsesRelay");
              ("nativeModels", Json.Array []);
              ("modelAliases", Json.Array []);
              ("createdAt", Json.Number "0");
              ("updatedAt", Json.Number "0") ])
  | other -> other

(* GET /api/provider/details is the original admin-only
   full ProviderConfig surface (providerStore.get): the
   edit dialog prefills group keys from it and the share
   export encrypts exactly this object, so sanitizing it
   made web shares carry no keys (user 2027-01-01 share
   receive/export). Same exposure class as the
   includesSecrets relay-config export, token-gated
   upstream; list projections stay masked. Defaults +
   apiKeyPreview mirror project_provider_public. *)
let provider_details_json provider =
  match provider with
  | Json.Object fields ->
      let preview =
        match provider_first_key provider with
        | Some key -> Some (preview_secret key)
        | None -> fld "apiKeyPreview" provider
      in
      let groups =
        Json.Array
          (fld_arr "groups" provider
          |> List.map (fun group ->
                 match group with
                 | Json.Object group_fields ->
                     Json.Object
                       (group_fields
                       @ List.filter
                           (fun (name, _) ->
                             not (List.mem_assoc name group_fields))
                           [ ("keys", Json.Array []);
                             ("groupRatio", Json.Number "1");
                             ("models", Json.Array []) ])
                 | other -> other))
      in
      let fields =
        List.filter
          (fun (name, _) -> name <> "groups" && name <> "apiKeyPreview")
          fields
        @ [ ("groups", groups) ]
        @ (match preview with
           | Some preview -> [ ("apiKeyPreview", Json.String preview) ]
           | None -> [])
      in
      Json.Object
        (fields
        @ List.filter
            (fun (name, _) -> not (List.mem_assoc name fields))
            [ ("kind", Json.String "responsesRelay");
              ("nativeModels", Json.Array []);
              ("modelAliases", Json.Array []);
              ("createdAt", Json.Number "0");
              ("updatedAt", Json.Number "0") ])
  | other -> other

let relay_list_item provider =
  let groups = fld_arr "groups" provider in
  let first = match groups with group :: _ -> Some group | [] -> None in
  let opt_str name value =
    ( name,
      match value with
      | Some text when String.trim text <> "" -> Json.String text
      | _ -> Json.Null )
  in
  let num_or_null name =
    ( name,
      match Json.find name provider with
      | Some (Json.Number _ as number) -> number
      | _ -> Json.Null )
  in
  let quota = Json.find "quotaUsd" provider in
  let used = Json.find "usedQuotaUsd" provider in
  let usage_rate =
    match (quota, used) with
    | Some q, Some u -> (
        match (Json.as_float q, Json.as_float u) with
        | Some q, Some u when q > 0. && u >= 0. ->
            Json.Number (Printf.sprintf "%g" (u /. q))
        | _ -> Json.Null)
    | _ -> Json.Null
  in
  Json.Object
    [ ("providerId", Json.String (fld_default "id" "" provider));
      ( "providerName",
        Json.String
          (fld_default "name" (fld_default "id" "" provider) provider) );
      ("kind", Json.String (fld_default "kind" "responsesRelay" provider));
      ("baseUrl", Json.String (fld_default "baseUrl" "" provider));
      opt_str "defaultModel" (fld "defaultModel" provider);
      opt_str "stationType" (fld "stationType" provider);
      opt_str "remark" (fld "remark" provider);
      ( "serviceProvider",
        Option.value (Json.find "serviceProvider" provider)
          ~default:Json.Null );
      ( "sharedImport",
        Option.value (Json.find "sharedImport" provider)
          ~default:Json.Null );
      num_or_null "quotaUsd";
      num_or_null "usedQuotaUsd";
      ("quotaUsageRate", usage_rate);
      ("groupCount", Json.Number (string_of_int (List.length groups)));
      ( "enabled",
        Json.Bool
          (groups = []
          || List.exists
               (fun group -> fld "status" group <> Some "disabled")
               groups) );
      opt_str "firstGroupId"
        (Option.bind first (fun group -> fld "id" group));
      opt_str "firstGroupName"
        (Option.bind first (fun group -> fld "name" group));
      ( "firstGroupRatio",
        match Option.bind first (fun group -> Json.find "groupRatio" group) with
        | Some (Json.Number _ as number) -> number
        | _ -> Json.Number "1" );
      opt_str "firstGroupProtocol"
        (Option.bind first (fun group -> fld "responseProtocol" group));
      ( "apiKeyConfigured",
        Json.Bool (provider_first_key provider <> None) );
      ( "createdAt",
        Option.value (Json.find "createdAt" provider)
          ~default:(Json.Number "0") );
      ( "updatedAt",
        Option.value (Json.find "updatedAt" provider)
          ~default:(Json.Number "0") ) ]

let relay_settings_list ~trashed =
  store_providers ()
  |> List.filter (fun provider ->
         let is_trashed =
           match Json.find "trashedAt" provider with
           | Some (Json.Number _) -> true
           | _ -> false
         in
         is_trashed = trashed)
  |> List.map relay_list_item

let find_provider id =
  List.find_opt
    (fun provider -> fld "id" provider = Some id)
    (store_providers ())

let slug_id name =
  let buf = Buffer.create (String.length name) in
  String.iter
    (fun c ->
      let c = Char.lowercase_ascii c in
      if
        (c >= 'a' && c <= 'z')
        || (c >= '0' && c <= '9')
        || c = '.' || c = '_' || c = ':' || c = '-'
      then Buffer.add_char buf c
      else Buffer.add_char buf '-')
    (String.trim name);
  let slug = Buffer.contents buf in
  let rec trim_left i =
    if i < String.length slug && slug.[i] = '-' then trim_left (i + 1)
    else i
  in
  let rec trim_right i =
    if i > 0 && slug.[i - 1] = '-' then trim_right (i - 1) else i
  in
  let start = trim_left 0 in
  let stop = trim_right (String.length slug) in
  if stop <= start then "provider"
  else String.sub slug start (stop - start)

(* Upsert one provider into cxu.json. Incoming groups with
   empty/masked keys keep the stored keys (detail views are
   masked, so an edit round-trip must not wipe the pool);
   an explicit apiKey replaces the provider-level key. *)
let save_provider ~provider ~api_key ~merge_into =
  let providers = store_providers () in
  let requested_id = String.trim (fld_default "id" "" provider) in
  let name = String.trim (fld_default "name" "" provider) in
  if name = "" then Error "providerName is required"
  else
    let merge_target =
      match merge_into with
      | Some id when String.trim id <> "" ->
          List.find_opt
            (fun entry -> fld "id" entry = Some (String.trim id))
            providers
      | _ ->
          if requested_id <> "" then None
          else
            List.find_opt
              (fun entry ->
                String.lowercase_ascii
                  (String.trim (fld_default "name" "" entry))
                = String.lowercase_ascii name)
              providers
    in
    match (merge_into, merge_target) with
    | Some id, None when String.trim id <> "" ->
        Error ("Provider not found: " ^ String.trim id)
    | _ ->
        let id =
          match merge_target with
          | Some target -> fld_default "id" requested_id target
          | None ->
              if requested_id <> "" then requested_id else slug_id name
        in
        let existing =
          match merge_target with
          | Some _ as target -> target
          | None ->
              List.find_opt
                (fun entry -> fld "id" entry = Some id)
                providers
        in
        let existing_groups =
          match existing with
          | Some entry -> fld_arr "groups" entry
          | None -> []
        in
        let incoming_groups = fld_arr "groups" provider in
        let groups =
          if incoming_groups = [] && existing_groups <> [] then
            existing_groups
          else
            List.map
              (fun group ->
                let keys =
                  fld_arr "keys" group
                  |> List.filter_map (function
                       | Json.String key
                         when String.trim key <> ""
                              && not (contains_sub key "...") ->
                           Some (Json.String (String.trim key))
                       | _ -> None)
                in
                if keys <> [] then set_fld "keys" (Json.Array keys) group
                else
                  let stored =
                    List.find_opt
                      (fun entry ->
                        fld "id" entry = fld "id" group
                        && fld "id" group <> None)
                      existing_groups
                  in
                  match stored with
                  | Some entry ->
                      set_fld "keys"
                        (Json.Array (fld_arr "keys" entry))
                        group
                  | None -> set_fld "keys" (Json.Array []) group)
              incoming_groups
        in
        let provider = set_fld "id" (Json.String id) provider in
        let provider = set_fld "groups" (Json.Array groups) provider in
        let provider =
          match api_key with
          | Some key when String.trim key <> "" ->
              set_fld "apiKey" (Json.String (String.trim key)) provider
          | _ -> (
              match existing with
              | Some entry -> (
                  match fld "apiKey" entry with
                  | Some key
                    when fld_default "apiKey" "" provider = "" ->
                      set_fld "apiKey" (Json.String key) provider
                  | _ -> provider)
              | None -> provider)
        in
        let created =
          match Json.find "createdAt" provider with
          | Some (Json.Number text) when text <> "0" -> Json.Number text
          | _ -> (
              match
                Option.bind existing (fun entry ->
                    Json.find "createdAt" entry)
              with
              | Some number -> number
              | None -> Json.Number (Printf.sprintf "%.0f" (now_ms ())))
        in
        let provider = set_fld "createdAt" created provider in
        let provider =
          set_fld "updatedAt"
            (Json.Number (Printf.sprintf "%.0f" (now_ms ())))
            provider
        in
        let provider =
          match provider_first_key provider with
          | Some key ->
              set_fld "apiKeyPreview"
                (Json.String (preview_secret key))
                provider
          | None -> provider
        in
        let next =
          List.filter
            (fun entry -> fld "id" entry <> Some id)
            providers
          @ [ provider ]
        in
        write_store next;
        Ok provider

let delete_provider id =
  write_store
    (List.filter
       (fun entry -> fld "id" entry <> Some id)
       (store_providers ()));
  Ok ()

let trash_provider id =
  match find_provider id with
  | None -> Error ("Provider not found: " ^ id)
  | Some provider ->
      let trashed =
        provider
        |> set_fld "trashedAt"
             (Json.Number (Printf.sprintf "%.0f" (now_ms ())))
        |> set_fld "updatedAt"
             (Json.Number (Printf.sprintf "%.0f" (now_ms ())))
      in
      write_store
        (List.map
           (fun entry -> if fld "id" entry = Some id then trashed else entry)
           (store_providers ()));
      Ok trashed

let restore_provider id =
  match find_provider id with
  | None -> Error ("Provider not found: " ^ id)
  | Some provider ->
      let restored =
        provider |> remove_fld "trashedAt"
        |> set_fld "updatedAt"
             (Json.Number (Printf.sprintf "%.0f" (now_ms ())))
      in
      write_store
        (List.map
           (fun entry ->
             if fld "id" entry = Some id then restored else entry)
           (store_providers ()));
      Ok restored

(* Run the cxu plugin's own sync (same code path as the
   TUI panel) so web edits materialize into opencode
   config and /model hot-loads. Missing binary is an
   explicit error, never a fake success. *)
let sync_relays () =
  let exe_dir = Filename.dirname Sys.executable_name in
  let candidates =
    [ Filename.concat exe_dir "cxu";
      Filename.concat exe_dir "cxu.exe";
      Filename.concat (config_dir ()) "plugins/cxu/cxu";
      Filename.concat (config_dir ()) "plugin/cxu/cxu";
      Filename.concat exe_dir "plugins/cxu/cxu";
      Filename.concat (Sys.getcwd ()) "plugins/cxu/cxu" ]
  in
  match
    List.find_opt
      (fun path ->
        try Unix.access path [ Unix.X_OK ]; true
        with Unix.Unix_error _ -> false)
      candidates
  with
  | None ->
      Error
        "relay saved to cxu.json but the cxu plugin binary was not found to sync into opencode config"
  | Some binary -> (
      try
        let output = run_capture [| binary; "sync" |] in
        if contains_sub output "cxu synced" then Ok ()
        else Error ("cxu sync failed: " ^ String.trim output)
      with exn ->
        Error ("cxu sync failed: " ^ Printexc.to_string exn))

let relay_settings_view provider =
  let groups =
    fld_arr "groups" provider
    |> List.map (fun group ->
           let opt name =
             ( name,
               match fld name group with
               | Some text when String.trim text <> "" ->
                   Json.String text
               | _ -> Json.Null )
           in
           Json.Object
             [ ("groupId", Json.String (fld_default "id" "" group));
               ( "groupName",
                 Json.String (fld_default "name" "" group) );
               opt "baseUrl";
               ("kind", Json.String (fld_default "kind" "text" group));
               ( "enabled",
                 Json.Bool (fld "status" group <> Some "disabled") );
               ( "groupRatio",
                 Option.value (Json.find "groupRatio" group)
                   ~default:(Json.Number "1") );
               ( "contextWindow",
                 Option.value (Json.find "contextWindow" group)
                   ~default:Json.Null );
               ( "models",
                 Json.Array
                   (fld_arr "models" group
                   |> List.filter (function
                        | Json.String _ -> true
                        | _ -> false)) );
               ( "modelCapabilities",
                 Option.value (Json.find "modelCapabilities" group)
                   ~default:(Json.Object []) );
               opt "responseProtocol";
               opt "responseProtocolMode";
               ( "claudeCodeHeadersEnabled",
                 Json.Bool
                   (Json.find "claudeCodeHeadersEnabled" group
                   = Some (Json.Bool true)) );
               opt "claudeCodeVersion";
               ( "commandBlacklistEnabled",
                 Json.Bool
                   (Json.find "commandBlacklistEnabled" group
                   <> Some (Json.Bool false)) );
               ( "commandBlacklist",
                 Json.Array (fld_arr "commandBlacklist" group) );
               ( "networkAllowlist",
                 Json.Array (fld_arr "networkAllowlist" group) );
               ( "apiKeyConfigured",
                 Json.Bool
                   (fld "authType" group = Some "none"
                   || provider_first_key
                        (Json.Object
                           [ ("groups", Json.Array [ group ]) ])
                      <> None
                   || provider_first_key provider <> None) ) ])
  in
  Json.Object
    [ ("providerId", Json.String (fld_default "id" "" provider));
      ("providerName", Json.String (fld_default "name" "" provider));
      ("kind", Json.String (fld_default "kind" "responsesRelay" provider));
      ("baseUrl", Json.String (fld_default "baseUrl" "" provider));
      ( "defaultModel",
        match fld "defaultModel" provider with
        | Some text when String.trim text <> "" -> Json.String text
        | _ -> Json.Null );
      ( "models",
        Json.Array
          (fld_arr "nativeModels" provider
          |> List.filter (function Json.String _ -> true | _ -> false)) );
      ("groups", Json.Array groups) ]

(* buildRelaySettingsProvider caliber for the HTTP
   create/update surface: name/baseUrl required, at
   least one group, group inputs merged onto existing
   groups by id/name, keys preserved when not resent. *)
let build_relay_provider ~body ~existing =
  let first_string names =
    List.find_map
      (fun name ->
        match fld name body with
        | Some text when String.trim text <> "" -> Some (String.trim text)
        | _ -> None)
      names
  in
  let name =
    match first_string [ "providerName"; "channelName"; "name" ] with
    | Some name -> Some name
    | None -> Option.bind existing (fun entry -> fld "name" entry)
  in
  let base_url =
    match first_string [ "baseUrl"; "baseURL" ] with
    | Some url -> Some url
    | None -> Option.bind existing (fun entry -> fld "baseUrl" entry)
  in
  match (name, base_url) with
  | None, _ -> Error "providerName is required"
  | _, None -> Error "baseUrl is required"
  | Some name, Some base_url ->
      let group_inputs =
        match Json.find "groups" body with
        | Some (Json.Array groups) -> groups
        | _ -> (
            match Json.find "group" body with
            | Some (Json.Object _ as group) -> [ group ]
            | _ ->
                if
                  List.exists
                    (fun key -> Json.find key body <> None)
                    [ "groupId"; "groupName"; "apiKey"; "groupRatio" ]
                then [ body ]
                else [])
      in
      if existing = None && group_inputs = [] then
        Error "At least one relay group is required"
      else
        let existing_groups =
          match existing with
          | Some entry -> fld_arr "groups" entry
          | None -> []
        in
        let build_group input =
          let explicit_id =
            match fld "groupId" input with
            | Some _ as id -> id
            | None -> fld "id" input
          in
          let requested_name =
            match fld "groupName" input with
            | Some _ as name -> name
            | None -> fld "name" input
          in
          let previous =
            match explicit_id with
            | Some id ->
                List.find_opt
                  (fun group -> fld "id" group = Some id)
                  existing_groups
            | None -> (
                match
                  List.find_opt
                    (fun group -> fld "name" group = requested_name)
                    existing_groups
                with
                | Some _ as found -> found
                | None ->
                    if
                      List.length existing_groups = 1
                      && List.length group_inputs = 1
                    then Some (List.hd existing_groups)
                    else None)
          in
          let group_name =
            match requested_name with
            | Some name when String.trim name <> "" -> Some name
            | _ -> Option.bind previous (fun group -> fld "name" group)
          in
          match group_name with
          | None -> Error "groupName is required"
          | Some group_name ->
              let id =
                match explicit_id with
                | Some id -> id
                | None -> (
                    match Option.bind previous (fun g -> fld "id" g) with
                    | Some id -> id
                    | None -> slug_id group_name)
              in
              let base =
                Option.value previous ~default:(Json.Object [])
              in
              let put name value json =
                match value with
                | Some value -> set_fld name value json
                | None -> json
              in
              let group = base in
              let group = set_fld "id" (Json.String id) group in
              let group = set_fld "name" (Json.String group_name) group in
              let group =
                put "baseUrl"
                  (match fld "baseUrl" input with
                   | Some _ as url -> Option.map (fun u -> Json.String u) url
                   | None ->
                       Option.map
                         (fun u -> Json.String u)
                         (fld "baseURL" input))
                  group
              in
              let group =
                put "kind"
                  (Option.map (fun v -> Json.String v) (fld "kind" input))
                  group
              in
              let group =
                match Json.find "enabled" input with
                | Some (Json.Bool enabled) ->
                    set_fld "status"
                      (Json.String
                         (if enabled then "enabled" else "disabled"))
                      group
                | _ ->
                    put "status"
                      (Option.map
                         (fun v -> Json.String v)
                         (fld "status" input))
                      group
              in
              let group =
                put "groupRatio"
                  (match Json.find "groupRatio" input with
                   | Some _ as ratio -> ratio
                   | None -> Json.find "ratio" input)
                  group
              in
              let group =
                put "models" (Json.find "models" input) group
              in
              let group =
                put "responseProtocol"
                  (Option.map
                     (fun v -> Json.String v)
                     (fld "responseProtocol" input))
                  group
              in
              let group =
                put "responseProtocolMode"
                  (Option.map
                     (fun v -> Json.String v)
                     (fld "responseProtocolMode" input))
                  group
              in
              let group =
                put "contextWindow" (Json.find "contextWindow" input)
                  group
              in
              let keys =
                match fld "apiKey" input with
                | Some key when String.trim key <> "" ->
                    Some (Json.Array [ Json.String (String.trim key) ])
                | _ -> (
                    match Json.find "keys" input with
                    | Some (Json.Array (_ :: _) as keys) -> Some keys
                    | _ -> None)
              in
              let group = put "keys" keys group in
              let group =
                if Json.find "keys" group = None then
                  set_fld "keys" (Json.Array []) group
                else group
              in
              let group =
                if Json.find "groupRatio" group = None then
                  set_fld "groupRatio" (Json.Number "1") group
                else group
              in
              let group =
                if Json.find "models" group = None then
                  set_fld "models" (Json.Array []) group
                else group
              in
              Ok group
        in
        let rec build_all acc = function
          | [] -> Ok (List.rev acc)
          | input :: rest -> (
              match build_group input with
              | Ok group -> build_all (group :: acc) rest
              | Error message -> Error message)
        in
        (match build_all [] group_inputs with
         | Error message -> Error message
         | Ok built ->
             let groups =
               if Json.find "replaceGroups" body = Some (Json.Bool true)
               then built
               else
                 let merged =
                   List.fold_left
                     (fun acc group ->
                       if
                         List.exists
                           (fun entry ->
                             fld "id" entry = fld "id" group)
                           acc
                       then
                         List.map
                           (fun entry ->
                             if fld "id" entry = fld "id" group then
                               group
                             else entry)
                           acc
                       else acc @ [ group ])
                     existing_groups built
                 in
                 merged
             in
             if groups = [] then
               Error "At least one relay group is required"
             else
               let provider =
                 Option.value existing ~default:(Json.Object [])
               in
               let provider =
                 set_fld "id"
                   (Json.String
                      (match existing with
                       | Some entry -> fld_default "id" "" entry
                       | None ->
                           Option.value
                             (first_string [ "providerId"; "id" ])
                             ~default:""))
                   provider
               in
               let provider = set_fld "name" (Json.String name) provider in
               let provider =
                 set_fld "baseUrl" (Json.String base_url) provider
               in
               let provider =
                 match fld "kind" body with
                 | Some kind -> set_fld "kind" (Json.String kind) provider
                 | None -> provider
               in
               let provider =
                 set_fld "groups" (Json.Array groups) provider
               in
               let models =
                 match Json.find "models" body with
                 | Some (Json.Array _ as models) -> Some models
                 | _ -> (
                     match Json.find "nativeModels" body with
                     | Some (Json.Array _ as models) -> Some models
                     | _ -> None)
               in
               let provider =
                 match models with
                 | Some models -> set_fld "nativeModels" models provider
                 | None -> provider
               in
               let provider =
                 match fld "defaultModel" body with
                 | Some model ->
                     set_fld "defaultModel" (Json.String model) provider
                 | None -> provider
               in
               Ok provider)

let export_bundle ~schema ~includes_secrets ~profile =
  let providers =
    store_providers ()
    |> List.map (fun provider ->
           if profile then
             let provider = remove_fld "apiKey" provider in
             let provider = remove_fld "apiKeyPreview" provider in
             set_fld "groups"
               (Json.Array
                  (fld_arr "groups" provider
                  |> List.map (fun group ->
                         set_fld "keys" (Json.Array []) group)))
               provider
           else provider)
  in
  Json.Object
    ([ ("schema", Json.String schema);
       ("exportedAt", Json.Number (Printf.sprintf "%.0f" (now_ms ()))) ]
    @ (if includes_secrets then
         [ ("includesSecrets", Json.Bool true) ]
       else [])
    @ [ ("providers", Json.Array providers) ]
    @
    if schema = "codex-react-ui.relay-backup.v1" then
      [ ( "providerSecrets",
          Json.Array
            (store_providers ()
            |> List.filter_map (fun provider ->
                   match fld "apiKey" provider with
                   | Some key when String.trim key <> "" ->
                       Some
                         (Json.Object
                            [ ( "providerId",
                                Json.String (fld_default "id" "" provider) );
                              ("apiKey", Json.String key) ])
                   | _ -> None)) ) ]
    else [])

let import_bundle ~schema ~require_secrets body =
  match Json.parse body with
  | Ok (Json.Object _ as json) ->
      if fld "schema" json <> Some schema then
        Error ("Unsupported schema: expected " ^ schema)
      else if
        require_secrets
        && Json.find "includesSecrets" json <> Some (Json.Bool true)
      then Error "Bundle must declare includesSecrets=true"
      else
        (match Json.find "providers" json with
         | Some (Json.Array imported) ->
             let providers = store_providers () in
             let merged =
               List.fold_left
                 (fun acc entry ->
                   let id = fld_default "id" "" entry in
                   if id = "" then acc
                   else
                     let existing =
                       List.find_opt
                         (fun existing -> fld "id" existing = Some id)
                         acc
                     in
                     let entry =
                       (* profile imports carry no keys: keep
                          stored keys for the same provider *)
                       match existing with
                       | Some existing
                         when provider_first_key entry = None ->
                           let entry =
                             match fld "apiKey" existing with
                             | Some key ->
                                 set_fld "apiKey" (Json.String key) entry
                             | None -> entry
                           in
                           set_fld "groups"
                             (Json.Array
                                (fld_arr "groups" entry
                                |> List.map (fun group ->
                                       let stored =
                                         List.find_opt
                                           (fun g ->
                                             fld "id" g = fld "id" group)
                                           (fld_arr "groups" existing)
                                       in
                                       match stored with
                                       | Some stored ->
                                           set_fld "keys"
                                             (Json.Array
                                                (fld_arr "keys" stored))
                                             group
                                       | None -> group)))
                             entry
                       | _ -> entry
                     in
                     List.filter
                       (fun existing -> fld "id" existing <> Some id)
                       acc
                     @ [ entry ])
                 providers imported
             in
             let merged =
               (* relay-backup providerSecrets land on the
                  provider apiKey field, same store *)
               fld_arr "providerSecrets" json
               |> List.fold_left
                    (fun acc secret ->
                      match
                        (fld "providerId" secret, fld "apiKey" secret)
                      with
                      | Some provider_id, Some key ->
                          List.map
                            (fun entry ->
                              if fld "id" entry = Some provider_id then
                                set_fld "apiKey" (Json.String key) entry
                              else entry)
                            acc
                      | _ -> acc)
                    merged
             in
             write_store merged;
             Ok
               (Json.Object
                  [ ( "importedProviders",
                      Json.Number
                        (string_of_int (List.length imported)) );
                    ( "providers",
                      Json.Array
                        (List.map project_provider_public merged) ) ])
         | _ -> Error "Bundle is missing providers")
  | _ -> Error "Bundle must be a JSON object"


let providers_json_public () =
  Json.Array
    (store_providers ()
    |> List.filter (fun provider ->
           match Json.find "trashedAt" provider with
           | Some (Json.Number _) -> false
           | _ -> true)
    |> List.map project_provider_public)


(* --- gateway/token stats: same cxu-requests.jsonl the
   cxu gateway appends and TUI cxu-stats reads (user
   2026-12-31: web stats must agree with ococ, no second
   accounting, no stub zeros). Cost: price book first
   (manual > OpenRouter, tier per step, currencies kept
   separate like the TUI sidebar), else the gateway's
   recorded costUsd. Bucket input is inclusive of cache
   (original tokenUsage normalization); total =
   input + output. Reasoning is inside outputTokens in
   the log, reported 0 separate. *)

let stats_path () =
  match Sys.getenv_opt "CXU_STATS" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "cxu-requests.jsonl"

(* Compact record, not the parsed Json tree: the log is
   append-only and unbounded between rotations, and every
   stats endpoint used to re-read + re-parse both files and
   re-scan assoc lists per field per entry (user
   2026-12-31: list loading very slow). Entries are parsed
   once, cached per file on (mtime, size), and only the
   appended tail is parsed when the file grows. *)
type gw_entry = {
  gw_at : float;
  gw_provider : string;
  gw_group : string;
  gw_model : string;
  gw_endpoint : string;
  gw_cli : string;
  gw_owner : string;
  gw_status : float;
  gw_ms : float;
  gw_input : float;
  gw_cached_read : float;
  gw_cache_write : float;
  gw_output : float;
  gw_cost_usd : float option;
  (* resolved price memo, keyed by price-store identity;
     avoids a model-key concat + hash per entry per
     aggregation *)
  mutable gw_price :
    (Web_price.store * Web_price.price option) option;
}

let gw_entry_of_json entry =
  let num name =
    match Option.bind (Json.find name entry) Json.as_float with
    | Some value when Float.is_finite value -> value
    | _ -> 0.
  in
  { gw_at = num "at";
    gw_provider = fld_default "provider" "" entry;
    gw_group = fld_default "group" "" entry;
    gw_model = fld_default "model" "" entry;
    gw_endpoint = fld_default "endpoint" "gateway" entry;
    gw_cli = fld_default "cliBackend" "unknown" entry;
    gw_owner = fld_default "ownerId" "admin" entry;
    gw_status = num "status";
    gw_ms = num "ms";
    gw_input = num "inputTokens";
    gw_cached_read = num "cachedInputTokens";
    gw_cache_write = num "cacheWriteInputTokens";
    gw_output = num "outputTokens";
    gw_cost_usd =
      (match
         Option.bind (Json.find "costUsd" entry) Json.as_float
       with
       | Some value when Float.is_finite value -> Some value
       | _ -> None);
    gw_price = None }

let gw_parse_lines text =
  String.split_on_char '\n' text
  |> List.filter_map (fun line ->
         if String.trim line = "" then None
         else
           match Json.parse line with
           | Ok (Json.Object _ as entry) ->
               Some (gw_entry_of_json entry)
           | _ -> None)

type gw_file_cache = {
  gw_path : string;
  gw_mtime : float;
  gw_size : int;
  (* bytes consumed as complete lines; a trailing
     unterminated line is parsed into [gw_remainder] for
     display but re-read on growth so a writer caught
     mid-append never loses or duplicates the entry *)
  gw_consumed : int;
  gw_head : string;
  gw_entries : gw_entry array;
  gw_remainder : gw_entry array;
}

let gw_cache : gw_file_cache list ref = ref []
let gw_cache_lock = Mutex.create ()

let gw_read_range path offset length =
  try
    let ic = open_in_bin path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () ->
        seek_in ic offset;
        really_input_string ic length)
    |> Option.some
  with _ -> None

let gw_head_of path size =
  match gw_read_range path 0 (min size 256) with
  | Some text -> Digest.to_hex (Digest.string text)
  | None -> ""

let gw_load_file path =
  let stat =
    try Some (Unix.stat path) with _ -> None
  in
  match stat with
  | None ->
      gw_cache :=
        List.filter (fun c -> c.gw_path <> path) !gw_cache;
      [||]
  | Some stat -> (
      let size = stat.Unix.st_size in
      let mtime = stat.Unix.st_mtime in
      let cached =
        List.find_opt (fun c -> c.gw_path = path) !gw_cache
      in
      let store cache =
        gw_cache :=
          cache
          :: List.filter (fun c -> c.gw_path <> path) !gw_cache;
        Array.append cache.gw_entries cache.gw_remainder
      in
      let full () =
        match gw_read_range path 0 size with
        | None -> [||]
        | Some text ->
            let consumed, remainder_text =
              match String.rindex_opt text '\n' with
              | Some index ->
                  ( index + 1,
                    String.sub text (index + 1)
                      (String.length text - index - 1) )
              | None -> (0, text)
            in
            store
              { gw_path = path; gw_mtime = mtime; gw_size = size;
                gw_consumed = consumed;
                gw_head = gw_head_of path size;
                gw_entries =
                  Array.of_list
                    (gw_parse_lines (String.sub text 0 consumed));
                gw_remainder =
                  Array.of_list (gw_parse_lines remainder_text) }
      in
      match cached with
      | Some cache
        when cache.gw_mtime = mtime && cache.gw_size = size ->
          Array.append cache.gw_entries cache.gw_remainder
      | Some cache
        when size > cache.gw_consumed
             && gw_head_of path size = cache.gw_head -> (
          (* append-only growth: parse only the new tail *)
          match
            gw_read_range path cache.gw_consumed
              (size - cache.gw_consumed)
          with
          | None -> full ()
          | Some tail ->
              let consumed_tail, remainder_text =
                match String.rindex_opt tail '\n' with
                | Some index ->
                    ( index + 1,
                      String.sub tail (index + 1)
                        (String.length tail - index - 1) )
                | None -> (0, tail)
              in
              store
                { cache with
                  gw_mtime = mtime; gw_size = size;
                  gw_consumed = cache.gw_consumed + consumed_tail;
                  gw_entries =
                    Array.append cache.gw_entries
                      (Array.of_list
                         (gw_parse_lines
                            (String.sub tail 0 consumed_tail)));
                  gw_remainder =
                    Array.of_list (gw_parse_lines remainder_text) })
      | _ -> full ())

let gateway_entries () =
  Mutex.lock gw_cache_lock;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock gw_cache_lock)
    (fun () ->
      let rotated = gw_load_file (stats_path () ^ ".1") in
      let current = gw_load_file (stats_path ()) in
      if Array.length rotated = 0 then current
      else if Array.length current = 0 then rotated
      else Array.append rotated current)

let entry_at entry = entry.gw_at

let entry_ok entry =
  entry.gw_status >= 200. && entry.gw_status < 300.

(* Per-entry pricing, in the cxu original's order of
   authority: the user's price book (manual > OpenRouter,
   the same book the TUI sidebar Token usage uses), then
   the relay's own modelRates from cxu.json (tokenPricing.ts
   resolveTokenUsageRate: provider rates over group rates,
   exact model, multipliers and groupRatio applied), then
   the gateway's recorded costUsd. No source knows a price
   = unknown (None): the original omits costUsd then and
   the panel renders --, never a fabricated $0.000000
   (user 2026-12-31: Gateway Stats cost all zero for
   deepseek-v4.1-flash-1017 -- the gateway had no rate so
   the log carried no costUsd, and the price-book lookup
   glued provider/group onto the model name and missed). *)
type entry_pricing = {
  p_usd : float option;
  p_costs : (Web_price.currency * float) list;
  p_breakdown : (float * float * float * float) option;
      (* input, cachedInput, cacheWrite, output *)
}

let unpriced = { p_usd = None; p_costs = []; p_breakdown = None }

(* cxu.json providers, mtime-cached: entry_cost runs per
   log line and the store must not be re-read per line.
   The path is part of the key so a CXU_STORE/HOME switch
   cannot serve the previous store on a stamp collision. *)
let store_providers_cache = ref ("", 0., -1, [])

let store_providers_cached () =
  let path = store_path () in
  let stamp =
    try
      let stat = Unix.stat path in
      (stat.Unix.st_mtime, stat.Unix.st_size)
    with Unix.Unix_error _ -> (0., -1)
  in
  let cached_path, mtime, size, providers =
    !store_providers_cache
  in
  if cached_path = path && (mtime, size) = stamp then providers
  else
    let providers = store_providers () in
    store_providers_cache :=
      (path, fst stamp, snd stamp, providers);
    providers

let json_float_field name json =
  Option.bind (Json.find name json) Json.as_float

(* A resolved modelRates row: the per-million rates plus
   every multiplier, so the per-entry cost is arithmetic
   only. Resolution scans providers/groups/rates and
   normalizes model names, so it is memoized per
   (provider, group, model); the providers list identity
   changes exactly when the store reloads, so it keys the
   memo (same pattern as the price-book memo below). *)
type model_rate = {
  mr_input : float;
  mr_cached : float;
  mr_write : float;
  mr_output : float;
  mr_input_mult : float;
  mr_cache_read_mult : float;
  mr_cache_write_mult : float;
  mr_output_mult : float;
  mr_group_ratio : float;
}

let model_rate_memo :
    (Json.t list
    * ((string * string * string), model_rate option) Hashtbl.t)
    option
    ref =
  ref None

(* modelRates resolution for one entry, or None. Rate
   lookup is exact model first, then normalized (date
   suffix dropped) so a rate set for deepseek-v4.1-flash
   prices deepseek-v4.1-flash-1017 requests. *)
let resolve_model_rate provider_id group_id model =
  let providers = store_providers_cached () in
  let table =
    match !model_rate_memo with
    | Some (cached, table) when cached == providers -> table
    | _ ->
        let table = Hashtbl.create 64 in
        model_rate_memo := Some (providers, table);
        table
  in
  let key = (provider_id, group_id, model) in
  match Hashtbl.find_opt table key with
  | Some resolved -> resolved
  | None ->
      let provider =
        List.find_opt
          (fun p ->
            fld_default "id" "" p = provider_id
            || fld_default "name" "" p = provider_id)
          providers
      in
      let resolved =
        match provider with
        | None -> None
        | Some provider -> (
            let group =
              List.find_opt
                (fun g ->
                  fld_default "id" "" g = group_id
                  || fld_default "name" "" g = group_id)
                (fld_arr "groups" provider)
            in
            let rates_of json = fld_arr "modelRates" json in
            let rates =
              match rates_of provider with
              | [] -> (
                  match group with
                  | Some g -> rates_of g
                  | None -> [])
              | rates -> rates
            in
            let rate =
              match
                List.find_opt
                  (fun r -> fld_default "model" "" r = model)
                  rates
              with
              | Some _ as exact -> exact
              | None ->
                  let wanted =
                    Web_price.normalize_model_name model
                  in
                  List.find_opt
                    (fun r ->
                      Web_price.normalize_model_name
                        (fld_default "model" "" r)
                      = wanted)
                    rates
            in
            match rate with
            | None -> None
            | Some rate -> (
                match
                  ( json_float_field "inputUsdPerMillion" rate,
                    json_float_field "outputUsdPerMillion" rate )
                with
                | Some input_rate, Some output_rate ->
                    let model_multiplier =
                      Option.value
                        (json_float_field "multiplier" rate)
                        ~default:1.
                    in
                    let multiplier name =
                      Option.value (json_float_field name rate)
                        ~default:model_multiplier
                    in
                    Some
                      { mr_input = input_rate;
                        mr_cached =
                          Option.value
                            (json_float_field
                               "cachedInputUsdPerMillion" rate)
                            ~default:input_rate;
                        mr_write =
                          Option.value
                            (json_float_field
                               "cacheWriteUsdPerMillion" rate)
                            ~default:input_rate;
                        mr_output = output_rate;
                        mr_input_mult =
                          multiplier "inputMultiplier";
                        mr_cache_read_mult =
                          multiplier "cacheReadMultiplier";
                        mr_cache_write_mult =
                          multiplier "cacheWriteMultiplier";
                        mr_output_mult =
                          multiplier "outputMultiplier";
                        mr_group_ratio =
                          (match group with
                           | Some g -> (
                               match
                                 json_float_field "groupRatio" g
                               with
                               | Some ratio when ratio >= 0. ->
                                   ratio
                               | _ -> 1.)
                           | None -> 1.) }
                | _ -> None))
      in
      Hashtbl.replace table key resolved;
      resolved

let model_rates_cost entry ~uncached ~cached_read ~cache_write
    ~output =
  match
    resolve_model_rate entry.gw_provider entry.gw_group
      entry.gw_model
  with
  | None -> None
  | Some rate ->
      let part tokens per_million mult =
        tokens *. per_million /. 1_000_000. *. mult
        *. rate.mr_group_ratio
      in
      let breakdown =
        ( part uncached rate.mr_input rate.mr_input_mult,
          part cached_read rate.mr_cached
            rate.mr_cache_read_mult,
          part cache_write rate.mr_write
            rate.mr_cache_write_mult,
          part output rate.mr_output rate.mr_output_mult )
      in
      let i, cr, cw, o = breakdown in
      let total = i +. cr +. cw +. o in
      Some
        { p_usd = Some total;
          p_costs = [ (Web_price.USD, total) ];
          p_breakdown = Some breakdown }

(* Price lookup memo: find_for_model normalizes every
   store name on a miss, and bucket aggregation called it
   (plus a price-file stat) once per log entry. The store
   list identity changes exactly when load_cached reloads,
   so it keys the memo. *)
let price_memo :
    (Web_price.store * (string, Web_price.price option) Hashtbl.t)
    option
    ref =
  ref None

let price_for_model prices model_key =
  let table =
    match !price_memo with
    | Some (store, table) when store == prices -> table
    | _ ->
        let table = Hashtbl.create 64 in
        price_memo := Some (prices, table);
        table
  in
  match Hashtbl.find_opt table model_key with
  | Some price -> price
  | None ->
      let price = Web_price.find_for_model prices model_key in
      Hashtbl.replace table model_key price;
      price

(* Per-entry resolved-price memo (gw_price), keyed by
   price-store identity: avoids a model-key concat + hash
   per entry per aggregation. *)
let entry_price prices entry =
  match entry.gw_price with
  | Some (store, price) when store == prices -> price
  | _ ->
      let model_key =
        entry.gw_provider ^ "/" ^ entry.gw_group ^ "/"
        ^ entry.gw_model
      in
      let price = price_for_model prices model_key in
      entry.gw_price <- Some (prices, price);
      price

let entry_cost prices entry =
  let input_total = entry.gw_input in
  let cached_read = entry.gw_cached_read in
  let cache_write = entry.gw_cache_write in
  let output = entry.gw_output in
  (* inputTokens is inclusive of cache in the log; legacy
     non-overlapping rows (input < cache sum) keep input
     as the uncached part, tokenPricing.ts caliber. *)
  let uncached =
    if input_total >= cached_read +. cache_write then
      input_total -. cached_read -. cache_write
    else max 0. input_total
  in
  match entry_price prices entry with
  | Some price ->
      let context = uncached +. cached_read +. cache_write in
      let rates =
        match price.Web_price.tier with
        | Some (threshold, tier_rates) when context > threshold ->
            tier_rates
        | _ -> price.Web_price.base
      in
      let part tokens rate = tokens *. max 0. rate /. 1_000_000. in
      let breakdown =
        ( part uncached rates.Web_price.input,
          part cached_read rates.Web_price.cache_read,
          part cache_write rates.Web_price.cache_write,
          part output rates.Web_price.output )
      in
      let i, cr, cw, o = breakdown in
      let amount = i +. cr +. cw +. o in
      { p_usd =
          (if price.Web_price.currency = Web_price.USD then
             Some amount
           else None);
        p_costs = [ (price.Web_price.currency, amount) ];
        p_breakdown =
          (if price.Web_price.currency = Web_price.USD then
             Some breakdown
           else None) }
  | None -> (
      match
        model_rates_cost entry ~uncached ~cached_read ~cache_write
          ~output
      with
      | Some pricing -> pricing
      | None -> (
          match entry.gw_cost_usd with
          | Some recorded ->
              { p_usd = Some recorded;
                p_costs = [ (Web_price.USD, recorded) ];
                p_breakdown = None }
          | None -> unpriced))

type bucket = {
  mutable b_input : float;
  mutable b_output : float;
  mutable b_cached_read : float;
  mutable b_cache_write : float;
  mutable b_cost_usd : float;
  mutable b_costs : (Web_price.currency * float) list;
  mutable b_breakdown : float * float * float * float;
  mutable b_unpriced : int;
  mutable b_count : int;
}

let empty_bucket () =
  { b_input = 0.; b_output = 0.; b_cached_read = 0.;
    b_cache_write = 0.; b_cost_usd = 0.; b_costs = [];
    b_breakdown = (0., 0., 0., 0.); b_unpriced = 0; b_count = 0 }

(* Add one entry with its already-resolved pricing: the
   summary aggregation resolves pricing once and adds the
   same entry to several buckets. *)
let bucket_add_pricing bucket entry pricing =
  let input =
    max entry.gw_input (entry.gw_cached_read +. entry.gw_cache_write)
  in
  bucket.b_input <- bucket.b_input +. input;
  bucket.b_output <- bucket.b_output +. entry.gw_output;
  bucket.b_cached_read <- bucket.b_cached_read +. entry.gw_cached_read;
  bucket.b_cache_write <- bucket.b_cache_write +. entry.gw_cache_write;
  (match pricing.p_usd with
   | Some usd -> bucket.b_cost_usd <- bucket.b_cost_usd +. usd
   | None ->
       if pricing.p_costs = [] then
         bucket.b_unpriced <- bucket.b_unpriced + 1);
  List.iter
    (fun (currency, amount) ->
      bucket.b_costs <-
        (match bucket.b_costs with
         | [ (only, prev) ] when only = currency ->
             [ (only, prev +. amount) ]
         | costs ->
             let prev =
               Option.value (List.assoc_opt currency costs)
                 ~default:0.
             in
             (currency, prev +. amount)
             :: List.remove_assoc currency costs))
    pricing.p_costs;
  (match pricing.p_breakdown with
   | Some (i, cr, cw, o) ->
       let bi, bcr, bcw, bo = bucket.b_breakdown in
       bucket.b_breakdown <- (bi +. i, bcr +. cr, bcw +. cw, bo +. o)
   | None -> ());
  bucket.b_count <- bucket.b_count + 1

let bucket_add prices bucket entry =
  bucket_add_pricing bucket entry (entry_cost prices entry)

let bucket_json bucket =
  let num value = Json.Number (Printf.sprintf "%g" value) in
  Json.Object
    [ ("input", num bucket.b_input);
      ("output", num bucket.b_output);
      ("cached", num (bucket.b_cached_read +. bucket.b_cache_write));
      ("total", num (bucket.b_input +. bucket.b_output));
      ("cost", num bucket.b_cost_usd);
      ("count", Json.Number (string_of_int bucket.b_count));
      ("cachedRead", num bucket.b_cached_read);
      ("cacheWrite", num bucket.b_cache_write);
      ("reasoning", Json.Number "0");
      ( "costBreakdown",
        let i, cr, cw, o = bucket.b_breakdown in
        Json.Object
          [ ("input", num i); ("cachedInput", num cr);
            ("cacheWrite", num cw); ("output", num o) ] );
      ( "unpricedCount",
        Json.Number (string_of_int bucket.b_unpriced) );
      ( "costsByCurrency",
        Json.Object
          (List.map
             (fun (currency, amount) ->
               (Web_price.currency_code currency, num amount))
             bucket.b_costs) );
      ("costText", Json.String (Web_price.format_totals bucket.b_costs)) ]

let bucket_of_entries ?prices entries =
  let prices =
    Option.value prices ~default:(Web_price.load_cached ())
  in
  let bucket = empty_bucket () in
  List.iter (bucket_add prices bucket) entries;
  bucket

let day_start_ms offset_days =
  let now = Unix.localtime (Unix.gettimeofday ()) in
  let tm =
    { now with
      Unix.tm_hour = 0; tm_min = 0; tm_sec = 0;
      tm_mday = now.Unix.tm_mday - offset_days }
  in
  fst (Unix.mktime tm) *. 1000.

let date_of_ms ms =
  let tm = Unix.localtime (ms /. 1000.) in
  Printf.sprintf "%04d-%02d-%02d" (tm.Unix.tm_year + 1900)
    (tm.Unix.tm_mon + 1) tm.Unix.tm_mday

let entries_since days entries =
  let cutoff = Unix.gettimeofday () *. 1000. -. (float_of_int days *. 86_400_000.) in
  Array.fold_left
    (fun acc entry ->
      if entry_at entry >= cutoff then entry :: acc else acc)
    [] entries
  |> List.rev

let gateway_overview ~days =
  let entries = gateway_entries () in
  let cutoff =
    Unix.gettimeofday () *. 1000. -. (float_of_int days *. 86_400_000.)
  in
  let today = day_start_ms 0 in
  let week = day_start_ms 6 in
  let month = day_start_ms 29 in
  (* daily boundaries, oldest first; single pass below
     instead of re-filtering all entries per day *)
  let bounds =
    Array.init (days + 1) (fun index ->
        day_start_ms (days - 1 - index))
  in
  let daily_count = Array.make days 0 in
  let daily_ok = Array.make days 0 in
  let total = ref 0 and ok_total = ref 0 in
  let n_today = ref 0 and n_week = ref 0 and n_month = ref 0 in
  Array.iter
    (fun entry ->
      let at = entry_at entry in
      if at >= today then incr n_today;
      if at >= week then incr n_week;
      if at >= month then incr n_month;
      if at >= cutoff then begin
        incr total;
        if entry_ok entry then incr ok_total
      end;
      if days > 0 && at >= bounds.(0) && at < bounds.(days) then begin
        let index = ref 0 in
        while !index < days - 1 && at >= bounds.(!index + 1) do
          incr index
        done;
        daily_count.(!index) <- daily_count.(!index) + 1;
        if entry_ok entry then
          daily_ok.(!index) <- daily_ok.(!index) + 1
      end)
    entries;
  let daily =
    List.init days (fun index ->
        Json.Object
          [ ("date", Json.String (date_of_ms bounds.(index)));
            ( "count",
              Json.Number (string_of_int daily_count.(index)) );
            ( "okCount",
              Json.Number (string_of_int daily_ok.(index)) );
            ( "failCount",
              Json.Number
                (string_of_int
                   (daily_count.(index) - daily_ok.(index))) ) ])
  in
  Json.Object
    [ ( "overview",
        Json.Object
          [ ("total", Json.Number (string_of_int !total));
            ("okCount", Json.Number (string_of_int !ok_total));
            ( "failCount",
              Json.Number (string_of_int (!total - !ok_total)) );
            ("pendingCount", Json.Number "0");
            ("today", Json.Number (string_of_int !n_today));
            ("thisWeek", Json.Number (string_of_int !n_week));
            ("thisMonth", Json.Number (string_of_int !n_month)) ] );
      ("daily", Json.Array daily) ]

let dimension_name dimension entry =
  let or_unknown value = if value = "" then "unknown" else value in
  match dimension with
  | "provider" -> or_unknown entry.gw_provider
  | "group" ->
      or_unknown entry.gw_provider ^ "/" ^ or_unknown entry.gw_group
  | "model" -> or_unknown entry.gw_model
  | "endpoint" -> entry.gw_endpoint
  | "cli" -> entry.gw_cli
  | "owner" -> entry.gw_owner
  | _ -> or_unknown entry.gw_provider

(* Direct aggregation into per-name accumulators: building
   per-group entry lists first allocated two cons cells per
   log entry per request and GC pauses dominated (user
   2026-12-31 list loading slow). *)
let fold_groups ~dimension ~days init add =
  let cutoff =
    Unix.gettimeofday () *. 1000.
    -. (float_of_int days *. 86_400_000.)
  in
  let table = Hashtbl.create 16 in
  Array.iter
    (fun entry ->
      if entry_at entry >= cutoff then begin
        let name = dimension_name dimension entry in
        let acc =
          match Hashtbl.find_opt table name with
          | Some acc -> acc
          | None ->
              let acc = init entry in
              Hashtbl.replace table name acc;
              acc
        in
        add acc entry
      end)
    (gateway_entries ());
  Hashtbl.fold (fun name acc rest -> (name, acc) :: rest) table []

type count_acc = {
  mutable c_total : int;
  mutable c_ok : int;
  c_provider : string;
}

let count_groups ~dimension ~days =
  fold_groups ~dimension ~days
    (fun entry ->
      { c_total = 0; c_ok = 0; c_provider = entry.gw_provider })
    (fun acc entry ->
      acc.c_total <- acc.c_total + 1;
      if entry_ok entry then acc.c_ok <- acc.c_ok + 1)

let gateway_by ~dimension ~days ~limit =
  count_groups ~dimension ~days
  |> List.map (fun (name, acc) ->
         ( acc.c_total,
           Json.Object
             [ ("name", Json.String name);
               ("providerId", Json.String acc.c_provider);
               ( "count",
                 Json.Number (string_of_int acc.c_total) );
               ("okCount", Json.Number (string_of_int acc.c_ok));
               ( "failCount",
                 Json.Number
                   (string_of_int (acc.c_total - acc.c_ok)) ) ] ))
  |> List.sort (fun (a, _) (b, _) -> compare b a)
  |> List.filteri (fun index _ -> index < limit)
  |> List.map snd

let gateway_by_status ~days ~limit =
  let cutoff =
    Unix.gettimeofday () *. 1000.
    -. (float_of_int days *. 86_400_000.)
  in
  let table = Hashtbl.create 16 in
  Array.iter
    (fun entry ->
      if entry_at entry >= cutoff then begin
        let status = int_of_float entry.gw_status in
        let acc =
          match Hashtbl.find_opt table status with
          | Some acc -> acc
          | None ->
              let acc =
                { c_total = 0; c_ok = 0; c_provider = "" }
              in
              Hashtbl.replace table status acc;
              acc
        in
        acc.c_total <- acc.c_total + 1;
        if entry_ok entry then acc.c_ok <- acc.c_ok + 1
      end)
    (gateway_entries ());
  Hashtbl.fold
    (fun status acc rest ->
      ( acc.c_total,
        Json.Object
          [ ( "statusCode",
              if status = 0 then Json.Null
              else Json.Number (string_of_int status) );
            ("count", Json.Number (string_of_int acc.c_total));
            ("okCount", Json.Number (string_of_int acc.c_ok));
            ( "failCount",
              Json.Number
                (string_of_int (acc.c_total - acc.c_ok)) ) ] )
      :: rest)
    table []
  |> List.sort (fun (a, _) (b, _) -> compare b a)
  |> List.filteri (fun index _ -> index < limit)
  |> List.map snd

let gateway_health ~days ~limit =
  count_groups ~dimension:"provider" ~days
  |> List.map (fun (name, acc) ->
         let total = acc.c_total in
         let rate =
           if total = 0 then 0.
           else float_of_int acc.c_ok /. float_of_int total
         in
         ( total,
           Json.Object
             [ ("name", Json.String name);
               ( "requestCount",
                 Json.Number (string_of_int total) );
               ("okCount", Json.Number (string_of_int acc.c_ok));
               ( "failCount",
                 Json.Number
                   (string_of_int (total - acc.c_ok)) );
               ( "successRate",
                 Json.Number (Printf.sprintf "%g" (rate *. 100.)) );
               ( "status",
                 Json.String
                   (if total = 0 then "unknown"
                    else if rate >= 0.95 then "healthy"
                    else if rate >= 0.8 then "degraded"
                    else "down") ) ] ))
  |> List.sort (fun (a, _) (b, _) -> compare b a)
  |> List.filteri (fun index _ -> index < limit)
  |> List.map snd

type perf_acc = {
  mutable p_total_ms : float;
  mutable p_count : int;
  p_bucket : bucket;
}

let gateway_performance ~dimension ~days ~limit =
  let prices = Web_price.load_cached () in
  fold_groups ~dimension ~days
    (fun _ ->
      { p_total_ms = 0.; p_count = 0; p_bucket = empty_bucket () })
    (fun acc entry ->
      acc.p_total_ms <- acc.p_total_ms +. entry.gw_ms;
      acc.p_count <- acc.p_count + 1;
      bucket_add prices acc.p_bucket entry)
  |> List.map (fun (name, acc) ->
         let avg =
           if acc.p_count = 0 then 0.
           else acc.p_total_ms /. float_of_int acc.p_count
         in
         ( avg,
           Json.Object
             [ ("name", Json.String name);
               ( "count",
                 Json.Number (string_of_int acc.p_count) );
               ("avgMs", Json.Number (Printf.sprintf "%g" avg));
               ( "avgLatencyMs",
                 Json.Number (Printf.sprintf "%g" avg) );
               ( "tokensPerSecond",
                 Json.Number
                   (Printf.sprintf "%g"
                      (if acc.p_total_ms > 0. then
                         acc.p_bucket.b_output
                         /. (acc.p_total_ms /. 1000.)
                       else 0.)) ) ] ))
  |> List.sort (fun (a, _) (b, _) -> compare a b)
  |> List.filteri (fun index _ -> index < limit)
  |> List.map snd

let gateway_requests ~limit ~offset ~provider_id ~group_id ~model ~ok
    ~status =
  let entries = gateway_entries () in
  (* newest first without reversing the whole log *)
  let filtered_rev =
    Array.fold_left
      (fun acc entry ->
        if
          (match provider_id with
           | Some id -> entry.gw_provider = id
           | None -> true)
          && (match group_id with
              | Some id -> entry.gw_group = id
              | None -> true)
          && (match model with
              | Some text -> contains_sub entry.gw_model text
              | None -> true)
          && (match ok with
              | Some wanted -> entry_ok entry = wanted
              | None -> true)
          && (match status with
              | Some "completed" -> entry_ok entry
              | Some "failed" -> not (entry_ok entry)
              | _ -> true)
        then entry :: acc
        else acc)
      [] entries
  in
  let total = List.length filtered_rev in
  let rec drop n = function
    | [] -> []
    | _ :: rest when n > 0 -> drop (n - 1) rest
    | list -> list
  in
  let rec take n = function
    | [] -> []
    | _ when n <= 0 -> []
    | head :: rest -> head :: take (n - 1) rest
  in
  let page = take limit (drop offset filtered_rev) in
  let prices = Web_price.load_cached () in
  let record index entry =
    let at = entry_at entry in
    let input =
      max entry.gw_input (entry.gw_cached_read +. entry.gw_cache_write)
    in
    let pricing = entry_cost prices entry in
    let num value = Json.Number (Printf.sprintf "%g" value) in
    Json.Object
      ([ ( "id",
          Json.String
            (Printf.sprintf "gw-%.0f-%d" at (offset + index)) );
        ("ownerId", Json.String "admin");
        ("endpoint", Json.String entry.gw_endpoint);
        ("providerId", Json.String entry.gw_provider);
        ("groupId", Json.String entry.gw_group);
        ("model", Json.String entry.gw_model);
        ("cliBackend", Json.String entry.gw_cli);
        ("stream", Json.Bool true);
        ( "upstreamStatus",
          Json.Number (string_of_int (int_of_float entry.gw_status)) );
        ("ok", Json.Bool (entry_ok entry));
        ( "status",
          Json.String (if entry_ok entry then "completed" else "failed") );
        ("source", Json.String "direct");
        ("startedAt", num at);
        ("latencyMs", num entry.gw_ms);
        ( "tokens",
          Json.Object
            [ ("total", num (input +. entry.gw_output));
              ("input", num input); ("output", num entry.gw_output);
              ("cachedRead", num entry.gw_cached_read);
              ("cacheWrite", num entry.gw_cache_write);
              ("reasoning", Json.Number "0") ] ) ]
      (* unknown price: costUsd omitted, panel shows --
         (original caliber), never $0.000000 *)
      @ (match pricing.p_usd with
         | Some usd -> [ ("costUsd", num usd) ]
         | None -> [])
      @ (match pricing.p_breakdown with
         | Some (i, cr, cw, o) ->
             [ ( "costBreakdown",
                 Json.Object
                   [ ("input", num i); ("cachedInput", num cr);
                     ("cacheWrite", num cw); ("output", num o) ] )
             ]
         | None -> [])
      @ [ ( "cacheHitRate",
            num
              (if input > 0. then
                 Float.round
                   (min 100.
                      (entry.gw_cached_read /. input *. 100.)
                   *. 10.)
                 /. 10.
               else 0.) );
          ("createdAt", num at); ("updatedAt", num at) ])
  in
  Json.Object
    [ ("entries", Json.Array (List.mapi record page));
      ( "nextCursor",
        if offset + limit < total then
          Json.String (string_of_int (offset + limit))
        else Json.Null ) ]

let gateway_tokens_summary () =
  let entries = gateway_entries () in
  let prices = Web_price.load_cached () in
  let now = Unix.localtime (Unix.gettimeofday ()) in
  let day = day_start_ms 0 in
  let week = day_start_ms ((now.Unix.tm_wday + 6) mod 7) in
  let month =
    let tm = { now with Unix.tm_mday = 1; tm_hour = 0; tm_min = 0; tm_sec = 0 } in
    fst (Unix.mktime tm) *. 1000.
  in
  let all = empty_bucket () in
  let b_month = empty_bucket () in
  let b_week = empty_bucket () in
  let b_day = empty_bucket () in
  Array.iter
    (fun entry ->
      let pricing = entry_cost prices entry in
      bucket_add_pricing all entry pricing;
      let at = entry_at entry in
      if at >= month then
        bucket_add_pricing b_month entry pricing;
      if at >= week then bucket_add_pricing b_week entry pricing;
      if at >= day then bucket_add_pricing b_day entry pricing)
    entries;
  Json.Object
    [ ("all", bucket_json all);
      ("month", bucket_json b_month);
      ("week", bucket_json b_week);
      ("day", bucket_json b_day) ]

let gateway_tokens_daily ~days =
  let entries = gateway_entries () in
  let prices = Web_price.load_cached () in
  let bounds =
    Array.init (days + 1) (fun index -> day_start_ms (days - 1 - index))
  in
  let buckets = Array.init days (fun _ -> empty_bucket ()) in
  if days > 0 then
    Array.iter
      (fun entry ->
        let at = entry_at entry in
        if at >= bounds.(0) && at < bounds.(days) then begin
          let index = ref 0 in
          while !index < days - 1 && at >= bounds.(!index + 1) do
            incr index
          done;
          bucket_add prices buckets.(!index) entry
        end)
      entries;
  List.init days (fun index ->
      match bucket_json buckets.(index) with
      | Json.Object fields ->
          Json.Object
            (("date", Json.String (date_of_ms bounds.(index)))
            :: fields)
      | other -> other)
  |> List.filter (fun row ->
         match Json.find "count" row with
         | Some (Json.Number "0") -> false
         | _ -> true)

let gateway_tokens_by ~dimension ~days ~limit =
  let prices = Web_price.load_cached () in
  fold_groups ~dimension ~days
    (fun entry -> (entry.gw_provider, empty_bucket ()))
    (fun (_, bucket) entry -> bucket_add prices bucket entry)
  |> List.map (fun (name, (provider, bucket)) ->
         ( bucket.b_input +. bucket.b_output,
           match bucket_json bucket with
           | Json.Object fields ->
               Json.Object
                 (("name", Json.String name)
                 :: ("providerId", Json.String provider)
                 :: fields)
           | other -> other ))
  |> List.sort (fun (a, _) (b, _) -> compare b a)
  |> List.filteri (fun index _ -> index < limit)
  |> List.map snd

let gateway_analytics ~mode ~dimension ~start_ms ~end_ms ~provider_id
    ~group_id ~model ~limit =
  let entries =
    gateway_entries ()
    |> Array.fold_left
         (fun acc entry ->
           if
             entry_at entry >= start_ms && entry_at entry <= end_ms
             && (match provider_id with
                 | Some id -> entry.gw_provider = id
                 | None -> true)
             && (match group_id with
                 | Some id -> entry.gw_group = id
                 | None -> true)
             && (match model with
                 | Some text -> contains_sub entry.gw_model text
                 | None -> true)
           then entry :: acc
           else acc)
         []
    |> List.rev
  in
  let prices = Web_price.load_cached () in
  let enrich bucket =
    match bucket_json bucket with
    | Json.Object fields ->
        Json.Object
          (fields
          @ [ ( "uncachedInput",
                Json.Number
                  (Printf.sprintf "%g"
                     (max 0. (bucket.b_input -. bucket.b_cached_read))) );
              ( "cacheHitRate",
                Json.Number
                  (Printf.sprintf "%g"
                     (if bucket.b_input > 0. then
                        Float.round
                          (bucket.b_cached_read /. bucket.b_input
                          *. 1000.)
                        /. 10.
                      else 0.)) ) ])
    | other -> other
  in
  match mode with
  | "daily" ->
      let days =
        max 1
          (int_of_float ((end_ms -. start_ms) /. 86_400_000.) + 1)
      in
      let buckets = Array.init days (fun _ -> empty_bucket ()) in
      List.iter
        (fun entry ->
          let index =
            int_of_float ((entry_at entry -. start_ms) /. 86_400_000.)
          in
          if index >= 0 && index < days then
            bucket_add prices buckets.(index) entry)
        entries;
      Json.Array
        (List.init days (fun index ->
             let start =
               start_ms +. (float_of_int index *. 86_400_000.)
             in
             match enrich buckets.(index) with
             | Json.Object fields ->
                 Json.Object
                   (("date", Json.String (date_of_ms start)) :: fields)
             | other -> other))
  | "dimension" ->
      let table = Hashtbl.create 16 in
      List.iter
        (fun entry ->
          let name = dimension_name dimension entry in
          let bucket =
            match Hashtbl.find_opt table name with
            | Some bucket -> bucket
            | None ->
                let bucket = empty_bucket () in
                Hashtbl.replace table name bucket;
                bucket
          in
          bucket_add prices bucket entry)
        entries;
      Json.Array
        (Hashtbl.fold (fun name bucket rest -> (name, bucket) :: rest)
           table []
        |> List.map (fun (name, bucket) ->
               ( bucket.b_input +. bucket.b_output,
                 match enrich bucket with
                 | Json.Object fields ->
                     Json.Object (("name", Json.String name) :: fields)
                 | other -> other ))
        |> List.sort (fun (a, _) (b, _) -> compare b a)
        |> List.filteri (fun index _ -> index < limit)
        |> List.map snd)
  | _ -> enrich (bucket_of_entries ~prices entries)

let gateway_reset () =
  let count = Array.length (gateway_entries ()) in
  List.iter
    (fun path -> try Sys.remove path with Sys_error _ -> ())
    [ stats_path (); stats_path () ^ ".1" ];
  Mutex.lock gw_cache_lock;
  gw_cache := [];
  Mutex.unlock gw_cache_lock;
  Json.Object
    [ ("gatewayDeleted", Json.Number (string_of_int count));
      ("usageDeleted", Json.Number (string_of_int count));
      ("scopeOwnerId", Json.Null) ]

let internal_version () = Web_host.internal_version ()

let build_digest () =
  try Digest.to_hex (Digest.file (asset_path ())) with _ -> ""

let status_json ~enabled ~recovery =
  Json.Object
    [ ("enabled", Json.Bool enabled);
      ("port", Json.Number (string_of_int (port ())));
      ("recovery", Json.Bool recovery);
      ("version", Json.String (internal_version ()));
      ("build", Json.String (build_digest ()));
      ( "webContainer",
        Json.Bool (Web_host.web_container ()) ) ]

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

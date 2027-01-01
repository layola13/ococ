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

(* --- relay upstream probes + catalog/free imports
   (cxu-web section 5): the front-end's
   POST /api/provider/fetch-models, /api/provider/test
   (+ test-chat alias), /api/provider/catalog/preview|import,
   /api/codex/relay-settings/free-ollama/import,
   .../omniroute-free/import and .../d2api/import.
   Semantics mirror the TUI cxu plugin (cxu_common.ml
   fetch_models_full / test_group / cxu-catalog), which
   mirrors the cxu original; this process does not link
   cxu_common, so the wire calibers are reproduced here.
   Keys travel only inside a 0600 curl config file (never
   argv, never logs, scrubbed out of upstream error text).
   The omniroute-free / free-ollama upstream definitions
   are not shipped in the front-end or this repo (the
   original server owned them; FREE_OLLAMA_ENABLED=false
   in shared), so those imports refresh an already-stored
   relay or import an explicitly supplied source/groups,
   and otherwise answer an explicit 501 instead of
   inventing an upstream. *)

let fld_strings name json =
  fld_arr name json
  |> List.filter_map (function
       | Json.String value when String.trim value <> "" ->
           Some (String.trim value)
       | _ -> None)

let dedup_strings values =
  let seen = Hashtbl.create 16 in
  List.filter
    (fun value ->
      if Hashtbl.mem seen value then false
      else begin
        Hashtbl.replace seen value ();
        true
      end)
    values

let strings_json values =
  Json.Array (List.map (fun value -> Json.String value) values)

let num_int value = Json.Number (string_of_int value)

let num_float value =
  Json.Number
    (if value = Float.floor value && Float.abs value < 1e15 then
       Printf.sprintf "%.0f" value
     else Printf.sprintf "%g" value)

let replace_all_sub text needle replacement =
  if needle = "" then text
  else
    let nlen = String.length needle in
    let buf = Buffer.create (String.length text) in
    let rec go i =
      if i + nlen <= String.length text
         && String.sub text i nlen = needle
      then begin
        Buffer.add_string buf replacement;
        go (i + nlen)
      end
      else if i < String.length text then begin
        Buffer.add_char buf text.[i];
        go (i + 1)
      end
    in
    go 0;
    Buffer.contents buf

(* upstream error bodies can echo the credential back;
   never relay it to the browser or a log *)
let scrub_secrets secrets text =
  List.fold_left
    (fun acc secret ->
      if String.trim secret = "" then acc
      else replace_all_sub acc (String.trim secret) "***")
    text secrets

let trim_trailing_slash text =
  let rec go len =
    if len > 0 && text.[len - 1] = '/' then go (len - 1) else len
  in
  String.sub text 0 (go (String.length text))

let strip_suffix_ci suffix text =
  let lt = String.lowercase_ascii text in
  if ends_with lt suffix then
    String.sub text 0 (String.length text - String.length suffix)
  else text

let contains_ci haystack needle =
  contains_sub (String.lowercase_ascii haystack) needle

let has_version_segment text =
  let lower = String.lowercase_ascii text in
  let len = String.length lower in
  let rec go i =
    if i + 2 >= len then false
    else if
      lower.[i] = '/' && lower.[i + 1] = 'v'
      && lower.[i + 2] >= '0' && lower.[i + 2] <= '9'
    then
      let rec digits j =
        if j < len && lower.[j] >= '0' && lower.[j] <= '9' then
          digits (j + 1)
        else j
      in
      let stop = digits (i + 2) in
      stop = len || lower.[stop] = '/' || go (i + 1)
    else go (i + 1)
  in
  go 0

let normalize_protocol = function
  | "responses" | "openai-responses" | "openai_response" ->
      "openai-response"
  | "chat" | "openai-compatible" | "compatible" -> "openai"
  | "claude" -> "anthropic"
  | "google" -> "gemini"
  | "mistral-chat" -> "mistral"
  | "cohere-chat" -> "cohere"
  | other -> other

let uri_encode_component text =
  let buf = Buffer.create (String.length text) in
  String.iter
    (fun c ->
      if
        (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || List.mem c [ '-'; '_'; '.'; '!'; '~'; '*'; '\''; '('; ')' ]
      then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c)))
    text;
  Buffer.contents buf

let redact_url url =
  match String.index_opt url '?' with
  | Some i -> String.sub url 0 i ^ "?key=***"
  | None -> url

(* prepareModelsEndpoint caliber (cxu_common): trailing #
   = raw base + /models; anthropic strips /anthropic|/claude;
   gemini /v1beta (or /openai); bigmodel paas v4; cohere
   /v1/models; default /v1/models unless versioned *)
let prepare_models_endpoint protocol raw_base =
  let base = trim_trailing_slash (String.trim raw_base) in
  let base, raw =
    if ends_with base "#" then
      (trim_trailing_slash (String.sub base 0 (String.length base - 1)), true)
    else (base, false)
  in
  let anthropic =
    protocol = "anthropic" || contains_ci base "anthropic"
    || contains_ci base "claude"
  in
  let gemini =
    protocol = "gemini"
    || contains_ci base "generativelanguage.googleapis.com"
    || contains_ci base "gemini"
  in
  if protocol = "cohere" then
    let base = strip_suffix_ci "/v2" base in
    if ends_with base "/v1" then base ^ "/models" else base ^ "/v1/models"
  else if anthropic then
    let base =
      base |> strip_suffix_ci "/anthropic" |> strip_suffix_ci "/claude"
    in
    if raw || ends_with base "/v1" then base ^ "/models"
    else base ^ "/v1/models"
  else if gemini then
    if
      ends_with base "/v1" || ends_with base "/v1beta"
      || ends_with (String.lowercase_ascii base) "/openai"
      || contains_sub base "/v1/" || contains_sub base "/v1beta/"
    then base ^ "/models"
    else base ^ "/v1beta/models"
  else if contains_ci base "bigmodel.cn" || contains_ci base "open.bigmodel"
  then
    if contains_sub base "/paas/v4" || contains_sub base "/v4" then
      base ^ "/models"
    else
      let trimmed =
        base |> strip_suffix_ci "/v4" |> strip_suffix_ci "/paas/v4"
      in
      trimmed ^ "/api/paas/v4/models"
  else if raw then base ^ "/models"
  else if has_version_segment base then base ^ "/models"
  else base ^ "/v1/models"

(* joinRelayEndpoint caliber: an override path replaces the
   default endpoint path; a base already ending /v1 (or
   /v1beta) is not duplicated *)
let join_relay_endpoint base path =
  let base = trim_trailing_slash (String.trim base) in
  let suffix = String.trim path in
  if
    String.length suffix >= 7
    && (String.sub suffix 0 7 = "http://"
        || (String.length suffix >= 8
            && String.sub suffix 0 8 = "https://"))
  then suffix
  else
    let suffix =
      if suffix = "" || suffix.[0] = '/' then suffix else "/" ^ suffix
    in
    let starts prefix =
      String.length suffix >= String.length prefix
      && String.sub suffix 0 (String.length prefix) = prefix
    in
    if ends_with base "/v1beta" && starts "/v1beta/" then
      String.sub base 0 (String.length base - 7) ^ suffix
    else if ends_with base "/v1" && starts "/v1/" then
      String.sub base 0 (String.length base - 3) ^ suffix
    else base ^ suffix

type upstream_reply = {
  up_status : int;
  up_body : string;
  up_elapsed_ms : int;
}

(* One curl subprocess per probe. Headers/url live in a
   0600 config file, the POST body in a 0600 temp file;
   neither reaches argv. Returns Error with a plain-words
   reason (timeout / size / transport), never the key. *)
let curl_request ~meth ~url ~headers ~body ~timeout_s ~max_bytes =
  let started = Unix.gettimeofday () in
  let elapsed_ms () =
    int_of_float ((Unix.gettimeofday () -. started) *. 1000.)
  in
  let config_path = Filename.temp_file "cxu-web-probe" ".curlrc" in
  let body_path =
    match body with
    | Some _ -> Some (Filename.temp_file "cxu-web-probe" ".body")
    | None -> None
  in
  let cleanup () =
    (try Sys.remove config_path with _ -> ());
    Option.iter (fun path -> try Sys.remove path with _ -> ()) body_path
  in
  let escape text =
    let text = replace_all_sub text "\\" "\\\\" in
    let text = replace_all_sub text "\"" "\\\"" in
    let text = replace_all_sub text "\n" " " in
    replace_all_sub text "\r" " "
  in
  try
    let oc = open_out_bin config_path in
    (try Unix.chmod config_path 0o600 with _ -> ());
    output_string oc "silent\n";
    List.iter
      (fun (name, value) ->
        output_string oc
          (Printf.sprintf "header = \"%s: %s\"\n" (escape name)
             (escape value)))
      headers;
    output_string oc (Printf.sprintf "url = \"%s\"\n" (escape url));
    close_out oc;
    (match (body, body_path) with
     | Some text, Some path ->
         let oc = open_out_bin path in
         (try Unix.chmod path 0o600 with _ -> ());
         output_string oc text;
         close_out oc
     | _ -> ());
    let argv =
      [ "curl"; "-s"; "-L"; "--post301"; "--post302"; "--post303";
        "--max-filesize"; string_of_int max_bytes; "-m";
        string_of_int timeout_s; "-K"; config_path; "-w";
        "\nCXU_HTTP_STATUS:%{http_code}" ]
      @ (if meth = "POST" then [ "-X"; "POST" ] else [])
      @ (match body_path with
         | Some path -> [ "--data-binary"; "@" ^ path ]
         | None -> [])
    in
    let ic, oc, ec =
      Unix.open_process_args_full "curl" (Array.of_list argv)
        (Unix.environment ())
    in
    close_out oc;
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 8192 in
    let total = ref 0 in
    (try
       while true do
         let count = input ic chunk 0 8192 in
         if count = 0 then raise End_of_file;
         total := !total + count;
         if Buffer.length buf <= max_bytes + 65536 then
           Buffer.add_subbytes buf chunk 0 count;
         if !total > max_bytes + 4194304 then raise End_of_file
       done
     with End_of_file -> ());
    let raw = Buffer.contents buf in
    let status = Unix.close_process_full (ic, oc, ec) in
    cleanup ();
    let marker = "\nCXU_HTTP_STATUS:" in
    let rec find i =
      if i + String.length marker > String.length raw then None
      else if String.sub raw i (String.length marker) = marker then
        Some i
      else find (i + 1)
    in
    let body_text, http_status =
      match find 0 with
      | Some index ->
          ( String.sub raw 0 index,
            int_of_string_opt
              (String.trim
                 (String.sub raw (index + String.length marker)
                    (String.length raw - index - String.length marker))) )
      | None -> (raw, None)
    in
    (match status with
     | Unix.WEXITED 0 -> (
         match http_status with
         | Some code when code > 0 ->
             Ok
               { up_status = code;
                 up_body = body_text;
                 up_elapsed_ms = elapsed_ms () }
         | _ -> Error "upstream returned no HTTP status")
     | Unix.WEXITED 28 ->
         Error
           (Printf.sprintf "request timed out after %ds: %s" timeout_s
              (redact_url url))
     | Unix.WEXITED 63 ->
         Error
           (Printf.sprintf "upstream response exceeds %d bytes" max_bytes)
     | Unix.WEXITED code ->
         Error
           (Printf.sprintf "curl failed (exit %d) fetching %s" code
              (redact_url url))
     | _ -> Error ("curl failed fetching " ^ redact_url url))
  with
  | Unix.Unix_error (Unix.ENOENT, _, _) ->
      cleanup ();
      Error "curl not found on PATH; install curl to probe relays"
  | exn ->
      cleanup ();
      Error ("upstream request failed: " ^ Printexc.to_string exn)

let is_http_url url =
  String.length url > 7
  && (String.sub url 0 7 = "http://"
      || (String.length url > 8 && String.sub url 0 8 = "https://"))

(* isFreeChannelGroup caliber: keyless is legitimate for
   these groups / authType=none only *)
let is_free_group provider group =
  let base =
    match fld "baseUrl" group with
    | Some url when url <> "" -> url
    | _ -> fld_default "baseUrl" "" provider
  in
  fld "authType" group = Some "none"
  || List.mem (fld_default "id" "" group)
       [ "opencode-free"; "opencode"; "cline-free"; "kilocode"; "d2api";
         "freebuff" ]
  || fld_default "id" "" provider = "freebuff"
  || fld_default "id" "" provider = "opencode-free"
  || fld_default "id" "" provider = "omniroute-free"
  || fld_default "id" "" provider = "free-ollama"
  || List.exists (contains_sub base)
       [ "opencode.ai"; "kilo.ai"; "cline.bot"; "freebuff"; "codebuff.com" ]

type relay_target = {
  rt_provider : Json.t option;
  rt_group : Json.t option;
  rt_base_url : string;
  rt_keys : string list;
  rt_protocol : string;
  rt_auth_type : string;
  rt_kind : string;
}

(* Resolve a fetch/test request against the store: the
   front-end sends form values for a new/edited channel
   (baseUrl + group key) or just providerId/groupId for a
   saved channel (test button sends no key at all), so
   stored baseUrl/key/protocol fill whatever is missing.
   A masked preview key ("abcd...wxyz") is never sent
   upstream; the stored key wins instead. *)
let resolve_relay_target body =
  let provider =
    match fld "providerId" body with
    | Some id when String.trim id <> "" -> find_provider (String.trim id)
    | _ -> None
  in
  let group =
    match (provider, fld "groupId" body) with
    | Some provider, Some group_id when String.trim group_id <> "" ->
        List.find_opt
          (fun entry -> fld "id" entry = Some (String.trim group_id))
          (fld_arr "groups" provider)
    | Some provider, _ -> (
        match fld_arr "groups" provider with
        | first :: _ -> Some first
        | [] -> None)
    | None, _ -> None
  in
  let group_or_empty = Option.value group ~default:(Json.Object []) in
  let provider_or_empty =
    Option.value provider ~default:(Json.Object [])
  in
  let first_nonempty values =
    List.find_map
      (fun value ->
        let value = String.trim value in
        if value = "" then None else Some value)
      values
  in
  let base_url =
    Option.value
      (first_nonempty
         [ fld_default "baseUrl" "" body;
           fld_default "baseURL" "" body;
           fld_default "baseUrl" "" group_or_empty;
           fld_default "baseUrl" "" provider_or_empty ])
      ~default:""
  in
  let kind =
    Option.value
      (first_nonempty
         [ fld_default "kind" "" body;
           fld_default "kind" "" provider_or_empty ])
      ~default:"responsesRelay"
  in
  let protocol =
    match
      first_nonempty
        [ fld_default "protocol" "" body;
          fld_default "responseProtocol" "" body;
          fld_default "responseProtocol" "" group_or_empty ]
    with
    | Some protocol -> normalize_protocol protocol
    | None -> (
        match kind with
        | "openai" | "ollama" | "lmstudio" -> "openai"
        | "anthropic" -> "anthropic"
        | "gemini" -> "gemini"
        | _ -> "openai-response")
  in
  let auth_type =
    Option.value
      (first_nonempty
         [ fld_default "authType" "" body;
           fld_default "authType" "" group_or_empty ])
      ~default:"inherit"
  in
  let stored_keys =
    let group_keys = dedup_strings (fld_strings "keys" group_or_empty) in
    let provider_key = String.trim (fld_default "apiKey" "" provider_or_empty) in
    match fld_default "credentialMode" "group" group_or_empty with
    | "provider" -> if provider_key = "" then group_keys else [ provider_key ]
    | _ ->
        if group_keys <> [] then group_keys
        else if provider_key = "" then []
        else [ provider_key ]
  in
  let input_key = String.trim (fld_default "apiKey" "" body) in
  let keys =
    if input_key <> "" && not (contains_sub input_key "...") then
      [ input_key ]
    else stored_keys
  in
  { rt_provider = provider;
    rt_group = group;
    rt_base_url = base_url;
    rt_keys = keys;
    rt_protocol = protocol;
    rt_auth_type = auth_type;
    rt_kind = kind }

(* fetch-models auth caliber (fetch_models_full) *)
let fetch_auth ~protocol ~auth_type ~key =
  if key = "" || auth_type = "none" then ([], None)
  else if auth_type = "google_query_key" && protocol = "gemini" then
    ([], Some key)
  else if auth_type = "google_query_key" then
    ([ ("x-goog-api-key", key) ], None)
  else
    let bearer = [ ("Authorization", "Bearer " ^ key) ] in
    if
      auth_type = "anthropic"
      || (auth_type = "inherit" && protocol = "anthropic")
    then
      ( [ ("x-api-key", key); ("anthropic-version", "2023-06-01") ]
        @ bearer,
        None )
    else if
      auth_type = "google_api_key"
      || (auth_type = "inherit" && protocol = "gemini")
    then ([ ("x-goog-api-key", key) ], None)
    else (bearer, None)

(* test auth caliber (auth_headers): native header on top
   of Authorization; google query key is gemini-only *)
let test_auth ~protocol ~auth_type ~key =
  if key = "" || auth_type = "none" then ([], None)
  else if auth_type = "google_query_key" && protocol = "gemini" then
    ([], Some key)
  else
    let bearer = [ ("Authorization", "Bearer " ^ key) ] in
    let headers =
      if
        auth_type = "bearer" || auth_type = "inherit"
        || protocol = "openai" || protocol = "openai-response"
      then bearer
      else []
    in
    let headers =
      if
        auth_type = "anthropic"
        || (auth_type = "inherit" && protocol = "anthropic")
      then
        headers
        @ [ ("x-api-key", key); ("anthropic-version", "2023-06-01") ]
        @ bearer
      else headers
    in
    let headers =
      if
        auth_type = "google_api_key" || auth_type = "google_query_key"
        || (auth_type = "inherit" && protocol = "gemini")
      then headers @ [ ("x-goog-api-key", key) ] @ bearer
      else headers
    in
    (dedup_strings (List.map fst headers)
     |> List.map (fun name -> (name, List.assoc name headers)),
     None)

let parse_model_ids body_text =
  match Json.parse body_text with
  | Error _ -> None
  | Ok json ->
      let items =
        match json with
        | Json.Array items -> items
        | _ ->
            let from field =
              match Json.find field json with
              | Some (Json.Array items) -> items
              | _ -> []
            in
            let nested =
              match Json.find "data" json with
              | Some data -> (
                  match Json.find "models" data with
                  | Some (Json.Array items) -> items
                  | _ -> [])
              | None -> []
            in
            from "data" @ from "models" @ nested
      in
      let strip_models_prefix name =
        let name = String.trim name in
        if String.length name > 7 && String.sub name 0 7 = "models/" then
          String.sub name 7 (String.length name - 7)
        else name
      in
      items
      |> List.filter_map (fun item ->
             let name =
               match item with
               | Json.String name -> Some name
               | _ ->
                   List.find_map
                     (fun field -> fld field item)
                     [ "id"; "model"; "name"; "baseModelId"; "displayName" ]
             in
             match name with
             | Some name when String.trim name <> "" ->
                 Some (strip_models_prefix name)
             | _ -> None)
      |> dedup_strings
      |> List.sort (fun a b ->
             String.compare (String.lowercase_ascii a)
               (String.lowercase_ascii b))
      |> Option.some

(* Shared fetch-models core; also used by the free/omni
   refresh paths. Error text is key-scrubbed. *)
let fetch_models_upstream target =
  if String.trim target.rt_base_url = "" then
    Error ("Base URL is required", "")
  else
    let endpoint =
      prepare_models_endpoint target.rt_protocol target.rt_base_url
    in
    let key = match target.rt_keys with first :: _ -> first | [] -> "" in
    let provider_or_empty =
      Option.value target.rt_provider ~default:(Json.Object [])
    in
    let group_or_empty =
      Option.value target.rt_group ~default:(Json.Object [])
    in
    if
      key = "" && target.rt_auth_type <> "none"
      && target.rt_provider <> None
      && not (is_free_group provider_or_empty group_or_empty)
      && not (List.mem target.rt_kind [ "ollama"; "lmstudio" ])
    then
      Error
        ( "no API key for this group: add one first (Key rotation \
           pool -> Add key), or set credentialMode=provider to \
           inherit the provider key",
          endpoint )
    else
      let headers, query_key =
        fetch_auth ~protocol:target.rt_protocol
          ~auth_type:target.rt_auth_type ~key
      in
      let url =
        match query_key with
        | Some query_key ->
            endpoint ^ "?key=" ^ uri_encode_component query_key
        | None -> endpoint
      in
      let headers =
        [ ("Accept", "application/json");
          ("User-Agent", "claude-cli/1.0.0 (external, cli)") ]
        @ headers
      in
      match
        curl_request ~meth:"GET" ~url ~headers ~body:None ~timeout_s:12
          ~max_bytes:10485760
      with
      | Error message -> Error (scrub_secrets target.rt_keys message, endpoint)
      | Ok reply ->
          if reply.up_status < 200 || reply.up_status >= 300 then
            Error
              ( Printf.sprintf "Failed to fetch models: HTTP %d%s"
                  reply.up_status
                  (if reply.up_body = "" then ""
                   else
                     " — "
                     ^ scrub_secrets target.rt_keys
                         (String.sub reply.up_body 0
                            (min 200 (String.length reply.up_body)))),
                endpoint )
          else
            (match parse_model_ids reply.up_body with
             | None ->
                 Error
                   ( "model list is not JSON from " ^ redact_url endpoint
                     ^ ": "
                     ^ scrub_secrets target.rt_keys
                         (String.sub reply.up_body 0
                            (min 120 (String.length reply.up_body))),
                     endpoint )
             | Some [] ->
                 Error ("No models found in provider response", endpoint)
             | Some models -> Ok (models, endpoint))

let relay_fetch_models body =
  let target = resolve_relay_target body in
  match fetch_models_upstream target with
  | Ok (models, endpoint) ->
      ( 200,
        Json.Object
          [ ( "models",
              Json.Array
                (List.map
                   (fun id -> Json.Object [ ("id", Json.String id) ])
                   models) );
            ("error", Json.Null);
            ("endpoint", Json.String (redact_url endpoint)) ] )
  | Error (message, endpoint) ->
      let status =
        if message = "Base URL is required" then 400 else 502
      in
      ( status,
        Json.Object
          [ ("models", Json.Array []);
            ("error", Json.String message);
            ("endpoint", Json.String (redact_url endpoint)) ] )

let test_prompt = "Reply with exactly: pong"

let relay_test body =
  let started = Unix.gettimeofday () in
  let elapsed_ms () =
    int_of_float ((Unix.gettimeofday () -. started) *. 1000.)
  in
  let target = resolve_relay_target body in
  let provider_or_empty =
    Option.value target.rt_provider ~default:(Json.Object [])
  in
  let group_or_empty =
    Option.value target.rt_group ~default:(Json.Object [])
  in
  let fail ?status_code ?endpoint ?model message =
    ( 200,
      Json.Object
        ([ ("ok", Json.Bool false);
           ("prompt", Json.String test_prompt);
           ("message", Json.String (scrub_secrets target.rt_keys message));
           ("elapsedMs", num_int (elapsed_ms ())) ]
         @ (match model with
            | Some model -> [ ("model", Json.String model) ]
            | None -> [])
         @ (match endpoint with
            | Some endpoint ->
                [ ("endpoint", Json.String (redact_url endpoint)) ]
            | None -> [])
         @
         match status_code with
         | Some code -> [ ("statusCode", num_int code) ]
         | None -> []) )
  in
  if String.trim target.rt_base_url = "" then
    fail "Base URL is required"
  else
    let default_model =
      match target.rt_protocol with
      | "anthropic" -> "claude-sonnet-4-5"
      | "gemini" -> "gemini-2.5-flash"
      | _ -> "gpt-4o-mini"
    in
    let model =
      match fld "model" body with
      | Some model when String.trim model <> "" -> String.trim model
      | _ -> (
          match fld_strings "models" group_or_empty with
          | first :: _ -> first
          | [] -> (
              match fld "defaultModel" provider_or_empty with
              | Some model when String.trim model <> "" -> model
              | _ -> (
                  match fld_strings "nativeModels" provider_or_empty with
                  | first :: _ -> first
                  | [] -> (
                      match fetch_models_upstream target with
                      | Ok (first :: _, _) -> first
                      | _ -> default_model))))
    in
    let base = target.rt_base_url in
    let strip_hash text =
      let text = trim_trailing_slash text in
      if ends_with text "#" then
        trim_trailing_slash (String.sub text 0 (String.length text - 1))
      else text
    in
    let versioned text =
      ends_with text "/v1beta" || has_version_segment text
    in
    let override = fld "endpointPathOverride" group_or_empty in
    let expand template =
      replace_all_sub template "{model}" (uri_encode_component model)
    in
    let user_message =
      Json.Object
        [ ("role", Json.String "user");
          ("content", Json.String test_prompt) ]
    in
    let chat_body extra =
      Json.to_string
        (Json.Object
           ([ ("model", Json.String model);
              ("messages", Json.Array [ user_message ]) ]
            @ extra))
    in
    let endpoint, request_body, label =
      match target.rt_protocol with
      | "anthropic" ->
          ( join_relay_endpoint base
              (match override with
               | Some path when path <> "" -> expand path
               | _ -> "/v1/messages"),
            Json.to_string
              (Json.Object
                 [ ("model", Json.String model);
                   ("max_tokens", num_int 24);
                   ("messages", Json.Array [ user_message ]) ]),
            "Anthropic Messages" )
      | "gemini" ->
          ( join_relay_endpoint base
              (expand
                 (match override with
                  | Some path when path <> "" -> path
                  | _ -> "/v1beta/models/{model}:generateContent")),
            Json.to_string
              (Json.Object
                 [ ( "contents",
                     Json.Array
                       [ Json.Object
                           [ ("role", Json.String "user");
                             ( "parts",
                               Json.Array
                                 [ Json.Object
                                     [ ("text", Json.String test_prompt) ] ]
                             ) ] ] );
                   ( "generationConfig",
                     Json.Object
                       [ ("maxOutputTokens", num_int 24);
                         ("temperature", num_int 0) ] ) ]),
            "Gemini generateContent" )
      | "mistral" ->
          let base = strip_hash base in
          ( (match override with
             | Some path when path <> "" ->
                 join_relay_endpoint base (expand path)
             | _ ->
                 if ends_with base "/chat/completions" then base
                 else if versioned base then base ^ "/chat/completions"
                 else base ^ "/v1/chat/completions"),
            chat_body
              [ ("max_tokens", num_int 24); ("temperature", num_int 0) ],
            "Mistral Chat" )
      | "cohere" ->
          let base = strip_hash base in
          ( (match override with
             | Some path when path <> "" ->
                 join_relay_endpoint base (expand path)
             | _ ->
                 if ends_with base "/chat" then base
                 else if ends_with base "/v2" then base ^ "/chat"
                 else base ^ "/v2/chat"),
            chat_body
              [ ("max_tokens", num_int 24); ("temperature", num_int 0) ],
            "Cohere Chat" )
      | "openai" ->
          let base = strip_hash base in
          ( (if ends_with base "/chat/completions" then base
             else if versioned base then base ^ "/chat/completions"
             else base ^ "/v1/chat/completions"),
            chat_body
              [ ("max_tokens", num_int 24); ("temperature", num_int 0) ],
            "Chat Completions" )
      | _ ->
          let base = strip_hash base in
          ( (if ends_with base "/responses" then base
             else if versioned base then base ^ "/responses"
             else base ^ "/v1/responses"),
            Json.to_string
              (Json.Object
                 [ ("model", Json.String model);
                   ("input", Json.String test_prompt);
                   ("max_output_tokens", num_int 24) ]),
            "Responses" )
    in
    if
      target.rt_keys = [] && target.rt_auth_type <> "none"
      && target.rt_provider <> None
      && not (is_free_group provider_or_empty group_or_empty)
      && not (List.mem target.rt_kind [ "ollama"; "lmstudio" ])
    then
      fail ~endpoint ~model
        "Relay provider and group have no upstream credential"
    else
      let attempts =
        if target.rt_keys = [] then [ "" ] else target.rt_keys
      in
      let rec try_keys = function
        | [] -> fail ~endpoint ~model (label ^ " test failed: all keys failed")
        | key :: remaining -> (
            let auth, query_key =
              test_auth ~protocol:target.rt_protocol
                ~auth_type:target.rt_auth_type ~key
            in
            let url =
              match query_key with
              | Some query_key ->
                  endpoint
                  ^ (if String.contains endpoint '?' then "&key="
                     else "?key=")
                  ^ uri_encode_component query_key
              | None -> endpoint
            in
            let headers =
              [ ("Accept", "application/json");
                ("Content-Type", "application/json");
                ("User-Agent", "claude-cli/1.0.0 (external, cli)") ]
              @ auth
            in
            match
              curl_request ~meth:"POST" ~url ~headers
                ~body:(Some request_body) ~timeout_s:60
                ~max_bytes:10485760
            with
            | Error message ->
                if remaining = [] then
                  fail ~endpoint ~model
                    (label ^ " test failed: " ^ message)
                else try_keys remaining
            | Ok reply ->
                if reply.up_status < 200 || reply.up_status >= 300 then
                  if remaining = [] then
                    fail ~endpoint ~model ~status_code:reply.up_status
                      (Printf.sprintf "%s test failed: HTTP %d - %s" label
                         reply.up_status
                         (String.sub reply.up_body 0
                            (min 240 (String.length reply.up_body))))
                  else try_keys remaining
                else
                  let content =
                    match Json.parse reply.up_body with
                    | Ok json ->
                        let rec find_text json =
                          match json with
                          | Json.Object fields ->
                              List.find_map
                                (fun (name, value) ->
                                  match (name, value) with
                                  | ( ("text" | "output_text" | "content"),
                                      Json.String value )
                                    when String.trim value <> "" ->
                                      Some (String.trim value)
                                  | _, Json.Array items ->
                                      List.find_map find_text items
                                  | _, Json.Object _ -> find_text value
                                  | _ -> None)
                                fields
                          | Json.Array items ->
                              List.find_map find_text items
                          | _ -> None
                        in
                        find_text json
                    | Error _ -> None
                  in
                  (match content with
                   | None ->
                       if remaining = [] then
                         fail ~endpoint ~model
                           ~status_code:reply.up_status
                           (label ^ " test returned no assistant content")
                       else try_keys remaining
                   | Some content
                     when not
                            (contains_sub
                               (String.lowercase_ascii content) "pong") ->
                       if remaining = [] then
                         fail ~endpoint ~model
                           ~status_code:reply.up_status
                           (label
                            ^ " test reply did not contain pong: "
                            ^ String.sub content 0
                                (min 120 (String.length content)))
                       else try_keys remaining
                   | Some content ->
                       ( 200,
                         Json.Object
                           [ ("ok", Json.Bool true);
                             ("model", Json.String model);
                             ("prompt", Json.String test_prompt);
                             ( "message",
                               Json.String
                                 (Printf.sprintf "ok %dms %s model %s: %s"
                                    (elapsed_ms ()) label model
                                    (scrub_secrets target.rt_keys
                                       (String.sub content 0
                                          (min 120
                                             (String.length content))))) );
                             ( "endpoint",
                               Json.String (redact_url endpoint) );
                             ("statusCode", num_int reply.up_status);
                             ("elapsedMs", num_int (elapsed_ms ())) ] )))
      in
      try_keys attempts

(* --- capability catalog preview/import (relayCatalog.ts
   caliber via cxu_common cxu-catalog): fetch is public
   (no Authorization ever), 2MB cap, success=true;
   normalize, derive one group per usable_group
   (id catalog:<name>), preview counts/changes,
   merge|replace import stores the full capabilityCatalog
   on the provider. Manual same-name groups are never
   hijacked; only catalogManaged groups are replaced. *)

let catalog_default_group ~name ~protocol =
  Json.Object
    [ ("id", Json.String (slug_id name));
      ("name", Json.String name);
      ("kind", Json.String "text");
      ( "capabilities",
        Json.Object
          [ ("text", Json.Bool true);
            ("imageGeneration", Json.Bool false);
            ("imageEdits", Json.Bool false) ] );
      ("status", Json.String "enabled");
      ("groupRatio", num_float 1.0);
      ("quotaUsd", Json.Null);
      ("usedQuotaUsd", num_float 0.0);
      ("priority", num_int 1);
      ("weight", num_int 0);
      ("keyMode", Json.String "polling");
      ("models", Json.Array []);
      ("supportedEndpointTypes", Json.Array []);
      ("responseProtocol", Json.String protocol);
      ("responseProtocolMode", Json.String "fixed");
      ("claudeCodeHeadersEnabled", Json.Bool false);
      ("promptCacheRouting", Json.String "auto");
      ("authType", Json.String "inherit");
      ("credentialMode", Json.String "group");
      ("catalogManaged", Json.Bool false);
      ("modelMapping", Json.Array []);
      ("advancedModelMapping", Json.Array []);
      ("statusCodeMapping", Json.Array []);
      ("autoBan", Json.Bool true);
      ("contextWindow", num_int 0);
      ("commandBlacklistEnabled", Json.Bool true);
      ("commandBlacklist", Json.Array []);
      ("networkAllowlist", Json.Array []);
      ("keys", Json.Array []);
      ("enableFallback", Json.Bool false);
      ("enableTieredContext", Json.Bool false);
      ("tieredContextRatios", Json.Array []) ]

let catalog_preferred_protocols group_name endpoints =
  let lower = String.lowercase_ascii group_name in
  let priority =
    if contains_sub lower "claude" then
      [ "anthropic"; "openai-response"; "openai"; "gemini" ]
    else if contains_sub lower "gemini" then
      [ "gemini"; "openai-response"; "openai"; "anthropic" ]
    else [ "openai-response"; "openai"; "anthropic"; "gemini" ]
  in
  List.filter (fun protocol -> List.mem protocol endpoints) priority

type catalog_preview_data = {
  cp_catalog : Json.t;
  cp_groups : Json.t list;
  cp_counts : Json.t;
  cp_changes : Json.t;
  cp_warnings : string list;
  cp_model_names : string list;
}

(* Normalize + derive; [existing] is the stored provider
   when previewing/importing onto one (None for a new
   channel draft: every group counts as an add). *)
let catalog_derive ~existing ~catalog ~source_text =
  if Json.find "success" catalog <> Some (Json.Bool true) then
    Error "Capability catalog success must be true"
  else
    let warnings = ref (fld_strings "warnings" catalog) in
    let warn message = warnings := message :: !warnings in
    let canonical_endpoint value =
      match String.lowercase_ascii (String.trim value) with
      | "vidoes" -> "videos"
      | "openai-responses-compact" -> "openai-response-compact"
      | "openai-responses-compaction-v2" ->
          "openai-response-compaction-v2"
      | other -> other
    in
    match Json.find "data" catalog with
    | Some (Json.Array raw_models) ->
        let seen = ref [] in
        let models =
          List.filter_map
            (fun model ->
              match fld "model_name" model with
              | None ->
                  warn "Skipped model because model_name is missing.";
                  None
              | Some name when List.mem name !seen ->
                  warn ("Skipped duplicate model_name " ^ name ^ ".");
                  None
              | Some name ->
                  seen := name :: !seen;
                  let endpoints =
                    fld_strings "supported_endpoint_types" model
                    |> List.map canonical_endpoint |> dedup_strings
                  in
                  Some
                    (model
                     |> set_fld "supported_endpoint_types"
                          (strings_json endpoints)
                     |> set_fld "enable_groups"
                          (strings_json
                             (dedup_strings
                                (fld_strings "enable_groups" model)))
                     |> set_fld "quota_type"
                          (num_int
                             (match Json.find "quota_type" model with
                              | Some value when Json.as_int value = Some 1 ->
                                  1
                              | _ -> 0))))
            raw_models
        in
        if models = [] then
          Error "Capability catalog contains no valid models"
        else
          let number_fields field =
            match Json.find field catalog with
            | Some (Json.Object fields) ->
                List.filter_map
                  (fun (name, value) ->
                    match Json.as_float value with
                    | Some number -> Some (name, number)
                    | None -> None)
                  fields
            | _ -> []
          in
          let group_ratio = ref (number_fields "group_ratio") in
          let usable =
            ref
              (match Json.find "usable_group" catalog with
               | Some (Json.Object fields) ->
                   List.filter_map
                     (fun (name, value) ->
                       match value with
                       | Json.String text -> Some (name, text)
                       | _ -> None)
                     fields
               | _ -> [])
          in
          let auto_groups =
            dedup_strings (fld_strings "auto_groups" catalog)
          in
          let referenced =
            List.concat_map (fld_strings "enable_groups") models
            |> dedup_strings
          in
          List.iter
            (fun name ->
              if not (List.mem_assoc name !usable) then begin
                usable := (name, name) :: !usable;
                warn
                  ("Group " ^ name
                   ^ " is referenced by a model but missing from \
                      usable_group.")
              end;
              if not (List.mem_assoc name !group_ratio) then begin
                group_ratio := (name, 1.0) :: !group_ratio;
                warn
                  ("Group " ^ name
                   ^ " is missing group_ratio; defaulted to 1.")
              end)
            referenced;
          let group_names =
            dedup_strings
              (List.map fst !usable @ List.map fst !group_ratio
               @ auto_groups @ referenced)
          in
          List.iter
            (fun name ->
              if not (List.mem_assoc name !usable) then
                usable := (name, name) :: !usable;
              if not (List.mem_assoc name !group_ratio) then
                group_ratio := (name, 1.0) :: !group_ratio;
              if not (List.mem name referenced) then
                warn ("Group " ^ name ^ " has no model membership."))
            group_names;
          let vendors =
            match Json.find "vendors" catalog with
            | Some (Json.Array items) -> items
            | _ ->
                warn "vendors is missing or is not an array.";
                []
          in
          let endpoints_obj =
            match Json.find "supported_endpoint" catalog with
            | Some (Json.Object fields) -> fields
            | _ -> []
          in
          let warning_list = dedup_strings (List.rev !warnings) in
          let normalized_catalog =
            Json.Object
              [ ("schema", Json.String "codex-react-ui.relay-catalog.v1");
                ("success", Json.Bool true);
                ("auto_groups", strings_json auto_groups);
                ("data", Json.Array models);
                ( "group_ratio",
                  Json.Object
                    (List.map
                       (fun (name, ratio) -> (name, num_float ratio))
                       !group_ratio) );
                ( "usable_group",
                  Json.Object
                    (List.map
                       (fun (name, text) -> (name, Json.String text))
                       !usable) );
                ("supported_endpoint", Json.Object endpoints_obj);
                ("vendors", Json.Array vendors);
                ( "imported_at",
                  num_int
                    (match Json.find "imported_at" catalog with
                     | Some value -> (
                         match Json.as_int value with
                         | Some stamp -> stamp
                         | None -> int_of_float (now_ms ()))
                     | None -> int_of_float (now_ms ())) );
                ( "source_hash",
                  Json.String
                    (match fld "source_hash" catalog with
                     | Some hash -> hash
                     | None ->
                         Digest.to_hex (Digest.string source_text)) );
                ("warnings", strings_json warning_list) ]
          in
          let existing_groups =
            match existing with
            | Some provider -> fld_arr "groups" provider
            | None -> []
          in
          let catalog_existing name =
            List.find_opt
              (fun group ->
                Json.find "catalogManaged" group = Some (Json.Bool true)
                && (fld "catalogGroupName" group = Some name
                    || fld "id" group = Some ("catalog:" ^ name)))
              existing_groups
          in
          let protocols =
            [ "openai-response"; "openai"; "anthropic"; "gemini";
              "mistral"; "cohere" ]
          in
          let imported =
            List.mapi
              (fun index group_name ->
                let group_models =
                  List.filter
                    (fun model ->
                      List.mem group_name
                        (fld_strings "enable_groups" model))
                    models
                in
                let endpoints =
                  List.concat_map
                    (fld_strings "supported_endpoint_types")
                    group_models
                  |> dedup_strings
                in
                let common =
                  match group_models with
                  | [] -> []
                  | first :: rest ->
                      List.fold_left
                        (fun acc model ->
                          List.filter
                            (fun endpoint ->
                              List.mem endpoint
                                (fld_strings "supported_endpoint_types"
                                   model))
                            acc)
                        (fld_strings "supported_endpoint_types" first)
                        rest
                in
                let common_protocols =
                  catalog_preferred_protocols group_name common
                in
                let union_protocols =
                  catalog_preferred_protocols group_name endpoints
                in
                let protocol =
                  match common_protocols @ union_protocols with
                  | first :: _ -> first
                  | [] -> "openai-response"
                in
                let lower_name = String.lowercase_ascii group_name in
                let image_group =
                  contains_sub lower_name "image"
                  || contains_sub lower_name "banana"
                  || contains_sub lower_name "video"
                  || (group_models <> []
                      && List.for_all
                           (fun model ->
                             (match Json.find "quota_type" model with
                              | Some value -> Json.as_int value = Some 1
                              | None -> false)
                             && List.exists
                                  (fun endpoint ->
                                    List.mem endpoint
                                      (fld_strings
                                         "supported_endpoint_types" model))
                                  [ "image-generation"; "image-edits";
                                    "videos" ])
                           group_models)
                in
                let generation =
                  List.mem "image-generation" endpoints
                  || List.mem lower_name
                       [ "gpt-image"; "gpt-image-adobe"; "gpt-azure" ]
                in
                let edits =
                  List.mem "image-edits" endpoints
                  || List.mem lower_name
                       [ "gpt-image"; "gpt-image-adobe"; "gpt-azure" ]
                in
                let image_config =
                  if not (generation || edits) then None
                  else
                    let default_model =
                      if
                        List.mem lower_name
                          [ "gpt-image"; "gpt-image-adobe" ]
                      then "gpt-image-2-count"
                      else if lower_name = "gpt-azure" then "gpt-image-2"
                      else
                        Option.value
                          (List.find_map
                             (fun model ->
                               if
                                 List.mem "image-generation"
                                   (fld_strings "supported_endpoint_types"
                                      model)
                               then fld "model_name" model
                               else None)
                             group_models)
                          ~default:""
                    in
                    Some
                      (Json.Object
                         ([ ("generations", Json.Bool generation);
                            ("edits", Json.Bool edits);
                            ("defaultModel", Json.String default_model);
                            ( "protocols",
                              strings_json
                                ((if generation then [ "openaiImages" ]
                                  else [])
                                 @ if edits then [ "openaiImageEdits" ]
                                   else []) );
                            ( "defaultProtocol",
                              Json.String
                                (if generation then "openaiImages"
                                 else "openaiImageEdits") ) ]
                          @
                          if lower_name = "gpt-image" then
                            [ ( "billing",
                                Json.Object
                                  [ ("mode", Json.String "per_image");
                                    ("usdPerImage", num_float 0.08);
                                    ("currency", Json.String "USD") ] ) ]
                          else if lower_name = "gpt-image-adobe" then
                            [ ( "billing",
                                Json.Object
                                  [ ("mode", Json.String "per_image");
                                    ("usdPerImage", num_float 0.12);
                                    ("currency", Json.String "USD") ] ) ]
                          else if lower_name = "gpt-azure" then
                            [ ( "billing",
                                Json.Object
                                  [ ( "mode",
                                      Json.String "token_multiplier" );
                                    ("multiplier", num_float 1.2);
                                    ("currency", Json.String "USD") ] );
                              ("availability", Json.String "constrained") ]
                          else []))
                in
                let has_text =
                  List.exists
                    (fun model ->
                      List.exists
                        (fun endpoint -> List.mem endpoint protocols)
                        (fld_strings "supported_endpoint_types" model))
                    group_models
                in
                let ratio =
                  Option.value (List.assoc_opt group_name !group_ratio)
                    ~default:1.0
                in
                let fresh =
                  catalog_default_group ~name:group_name ~protocol
                  |> set_fld "id" (Json.String ("catalog:" ^ group_name))
                  |> set_fld "kind"
                       (Json.String (if image_group then "image" else "text"))
                  |> set_fld "capabilities"
                       (Json.Object
                          [ ( "text",
                              Json.Bool
                                (if image_group then false
                                 else has_text || not image_group) );
                            ( "imageGeneration",
                              Json.Bool (generation || image_group) );
                            ("imageEdits", Json.Bool (edits || image_group)) ])
                  |> set_fld "responseProtocolMode"
                       (Json.String
                          (if common_protocols <> [] || group_models = []
                           then "fixed"
                           else "model_auto"))
                  |> set_fld "groupRatio" (num_float ratio)
                  |> set_fld "priority" (num_int (index + 1))
                  |> set_fld "models"
                       (strings_json
                          (List.filter_map (fld "model_name") group_models))
                  |> set_fld "supportedEndpointTypes"
                       (strings_json endpoints)
                  |> set_fld "catalogGroupName" (Json.String group_name)
                  |> set_fld "catalogManaged" (Json.Bool true)
                  |> set_fld "credentialMode" (Json.String "provider")
                  |> set_fld "autoBan" (Json.Bool true)
                  |> set_fld "remark"
                       (Json.String
                          (Option.value
                             (List.assoc_opt group_name !usable)
                             ~default:group_name))
                in
                let fresh =
                  match image_config with
                  | Some config -> set_fld "image" config fresh
                  | None -> fresh
                in
                match catalog_existing group_name with
                | None -> fresh
                | Some existing_group ->
                    List.fold_left
                      (fun acc field ->
                        match Json.find field existing_group with
                        | Some value -> set_fld field value acc
                        | None -> acc)
                      (set_fld "id"
                         (Json.String
                            (fld_default "id"
                               ("catalog:" ^ group_name) existing_group))
                         fresh)
                      [ "status"; "quotaUsd"; "usedQuotaUsd"; "priority";
                        "weight"; "keyMode"; "keys"; "credentialMode";
                        "endpointPathOverride"; "modelMapping";
                        "advancedModelMapping"; "statusCodeMapping"; "tag";
                        "requestLimit"; "requestIntervalSeconds";
                        "contextWindow"; "enableFallback";
                        "fallbackChannelId"; "fallbackGroupName";
                        "enableTieredContext"; "tieredContextRatios";
                        "baseUrl"; "authType"; "responseProtocol";
                        "responseProtocolMode"; "image"; "capabilities";
                        "autoBan"; "claudeCodeHeadersEnabled";
                        "claudeCodeVersion"; "promptCacheRouting";
                        "commandBlacklistEnabled"; "commandBlacklist";
                        "networkAllowlist" ])
              group_names
          in
          let add_count =
            List.length
              (List.filter
                 (fun name -> catalog_existing name = None)
                 group_names)
          in
          let unchanged_count =
            List.length
              (List.filter
                 (fun group ->
                   match
                     catalog_existing (fld_default "name" "" group)
                   with
                   | None -> false
                   | Some old ->
                       fld_strings "models" old = fld_strings "models" group
                       && (match
                             ( Json.find "groupRatio" old,
                               Json.find "groupRatio" group )
                           with
                           | Some a, Some b ->
                               Json.as_float a = Json.as_float b
                           | _ -> false)
                       && fld_default "kind" "" old
                          = fld_default "kind" "" group
                       && fld_strings "supportedEndpointTypes" old
                          = fld_strings "supportedEndpointTypes" group)
                 imported)
          in
          let remove_count =
            List.length
              (List.filter
                 (fun group ->
                   Json.find "catalogManaged" group = Some (Json.Bool true)
                   && not
                        (List.mem
                           (Option.value (fld "catalogGroupName" group)
                              ~default:(fld_default "name" "" group))
                           group_names))
                 existing_groups)
          in
          let update_count =
            List.length group_names - add_count - unchanged_count
          in
          Ok
            { cp_catalog = normalized_catalog;
              cp_groups = imported;
              cp_counts =
                Json.Object
                  [ ("models", num_int (List.length models));
                    ("groups", num_int (List.length imported));
                    ("vendors", num_int (List.length vendors));
                    ("endpoints", num_int (List.length endpoints_obj)) ];
              cp_changes =
                Json.Object
                  [ ("add", num_int add_count);
                    ("update", num_int update_count);
                    ("remove", num_int remove_count);
                    ("unchanged", num_int unchanged_count) ];
              cp_warnings = warning_list;
              cp_model_names =
                List.filter_map (fld "model_name") models }
    | _ -> Error "Capability catalog is missing data[]"

let catalog_preview_json provider_id preview =
  Json.Object
    [ ("provider_id", Json.String provider_id);
      ("counts", preview.cp_counts);
      ("changes", preview.cp_changes);
      ("groups", Json.Array preview.cp_groups);
      ("warnings", strings_json preview.cp_warnings);
      ("catalog", preview.cp_catalog) ]

(* Resolve the catalog input: inline [catalog] object, or
   [catalog_url] fetched publicly (no Authorization, 2MB,
   15s -- catalog fetch caliber). *)
let catalog_input body =
  match Json.find "catalog" body with
  | Some (Json.Object _ as catalog) ->
      Ok (catalog, Json.to_string catalog)
  | Some _ -> Error "catalog must be a JSON object"
  | None -> (
      let url =
        match fld "catalog_url" body with
        | Some url -> Some url
        | None -> fld "catalogUrl" body
      in
      match url with
      | None -> Error "catalog or catalog_url is required"
      | Some url ->
          let url = String.trim url in
          if not (is_http_url url) then
            Error "catalog URL must start with http:// or https://"
          else
            match
              curl_request ~meth:"GET" ~url
                ~headers:[ ("Accept", "application/json") ] ~body:None
                ~timeout_s:15 ~max_bytes:2097152
            with
            | Error message -> Error message
            | Ok reply ->
                if reply.up_status < 200 || reply.up_status >= 300 then
                  Error
                    (Printf.sprintf
                       "Capability catalog request failed (%d)"
                       reply.up_status)
                else if String.length reply.up_body > 2 * 1024 * 1024
                then Error "Capability catalog response exceeds 2 MB"
                else
                  (match Json.parse reply.up_body with
                   | Ok (Json.Object _ as catalog) ->
                       Ok (catalog, reply.up_body)
                   | Ok _ ->
                       Error "Capability catalog response is not valid JSON"
                   | Error _ ->
                       Error "Capability catalog response is not valid JSON"))

let catalog_provider_id body =
  match fld "provider_id" body with
  | Some id -> String.trim id
  | None -> String.trim (fld_default "providerId" "" body)

let relay_catalog_preview body =
  let provider_id = catalog_provider_id body in
  let existing =
    if provider_id = "" then None else find_provider provider_id
  in
  if provider_id <> "" && existing = None then
    (404, Json.Object [ ("error", Json.String "Relay not found") ])
  else
    match catalog_input body with
    | Error message ->
        (400, Json.Object [ ("error", Json.String message) ])
    | Ok (catalog, source_text) -> (
        match catalog_derive ~existing ~catalog ~source_text with
        | Error message ->
            (400, Json.Object [ ("error", Json.String message) ])
        | Ok preview -> (200, catalog_preview_json provider_id preview))

let relay_catalog_import body =
  let provider_id = catalog_provider_id body in
  let mode = fld_default "mode" "merge" body in
  if provider_id = "" then
    (400, Json.Object [ ("error", Json.String "provider_id is required") ])
  else if mode <> "merge" && mode <> "replace" then
    ( 400,
      Json.Object
        [ ("error", Json.String "mode must be merge or replace") ] )
  else
    match find_provider provider_id with
    | None ->
        (404, Json.Object [ ("error", Json.String "Relay not found") ])
    | Some existing -> (
        match catalog_input body with
        | Error message ->
            (400, Json.Object [ ("error", Json.String message) ])
        | Ok (catalog, source_text) -> (
            match
              catalog_derive ~existing:(Some existing) ~catalog
                ~source_text
            with
            | Error message ->
                (400, Json.Object [ ("error", Json.String message) ])
            | Ok preview ->
                let incoming_names =
                  List.filter_map (fld "catalogGroupName") preview.cp_groups
                in
                let kept =
                  List.filter
                    (fun group ->
                      if
                        Json.find "catalogManaged" group
                        <> Some (Json.Bool true)
                      then true
                      else
                        let name =
                          Option.value (fld "catalogGroupName" group)
                            ~default:(fld_default "name" "" group)
                        in
                        if List.mem name incoming_names then false
                        else if mode = "replace" then false
                        else true)
                    (fld_arr "groups" existing)
                in
                let provider =
                  existing
                  |> set_fld "groups"
                       (Json.Array (kept @ preview.cp_groups))
                  |> set_fld "capabilityCatalog" preview.cp_catalog
                  |> set_fld "nativeModels"
                       (strings_json
                          (dedup_strings
                             (fld_strings "nativeModels" existing
                              @ preview.cp_model_names)))
                  |> set_fld "channelMode" (Json.String "advanced")
                  |> set_fld "updatedAt"
                       (Json.Number (Printf.sprintf "%.0f" (now_ms ())))
                in
                let provider =
                  match fld "catalog_url" body with
                  | Some url when String.trim url <> "" ->
                      set_fld "capabilityCatalogUrl"
                        (Json.String (String.trim url)) provider
                  | _ -> provider
                in
                write_store
                  (List.map
                     (fun entry ->
                       if fld "id" entry = Some provider_id then provider
                       else entry)
                     (store_providers ()));
                match sync_relays () with
                | Error message ->
                    (400, Json.Object [ ("error", Json.String message) ])
                | Ok () ->
                    let base = catalog_preview_json provider_id preview in
                    (match base with
                     | Json.Object fields ->
                         ( 200,
                           Json.Object
                             (fields
                              @ [ ( "provider",
                                    project_provider_public provider );
                                  ("mode", Json.String mode) ]) )
                     | _ -> (200, base))))

(* --- free-ollama / omniroute-free / d2api imports ---
   The original server owned the upstream definitions
   (public ollama server list; CodexUltraFree group
   topology incl. the d2api duck route); neither the
   front-end nor this repo ships them, and the free-ollama
   card is gated off in shared (FREE_OLLAMA_ENABLED=false).
   These handlers therefore do the real import/refresh
   work for (a) an already-stored relay (refresh each
   group's models from its own baseUrl), (b) an explicitly
   supplied sourceUrl / upstream / groups definition, and
   answer an explicit 501 naming the missing upstream
   definition otherwise -- never a fabricated import. *)

let upsert_provider provider =
  let id = fld_default "id" "" provider in
  let providers = store_providers () in
  if List.exists (fun entry -> fld "id" entry = Some id) providers then
    write_store
      (List.map
         (fun entry -> if fld "id" entry = Some id then provider else entry)
         providers)
  else write_store (providers @ [ provider ])

let managed_group ~id ~name ~base_url ~protocol ~auth_type ~models =
  catalog_default_group ~name ~protocol
  |> set_fld "id" (Json.String id)
  |> set_fld "baseUrl" (Json.String base_url)
  |> set_fld "authType" (Json.String auth_type)
  |> set_fld "credentialMode" (Json.String "group")
  |> set_fld "models" (strings_json models)
  |> set_fld "catalogManaged" (Json.Bool false)

(* Refresh one stored group's model list from its own
   baseUrl (group override wins, provider baseUrl is the
   fallback), preserving every other group field. *)
let refresh_group_models provider group =
  let body =
    Json.Object
      [ ("providerId", Json.String (fld_default "id" "" provider));
        ("groupId", Json.String (fld_default "id" "" group)) ]
  in
  let target = resolve_relay_target body in
  match fetch_models_upstream target with
  | Ok (models, _endpoint) ->
      Ok (set_fld "models" (strings_json models) group, models)
  | Error (message, _endpoint) -> Error message

(* Bounded parallel map for group/server probes: each
   probe is a curl subprocess, so threads only wait. *)
let parallel_map ~width f items =
  let items = Array.of_list items in
  let results = Array.make (Array.length items) None in
  let next = ref 0 in
  let mutex = Mutex.create () in
  let worker () =
    let rec loop () =
      Mutex.lock mutex;
      let index = !next in
      incr next;
      Mutex.unlock mutex;
      if index < Array.length items then begin
        results.(index) <- Some (f items.(index));
        loop ()
      end
    in
    loop ()
  in
  let threads =
    List.init (min width (max 1 (Array.length items))) (fun _ ->
        Thread.create worker ())
  in
  List.iter Thread.join threads;
  Array.to_list results |> List.map Option.get

let free_ollama_import body =
  let source_url =
    match fld "sourceUrl" body with
    | Some url when String.trim url <> "" -> Some (String.trim url)
    | _ -> (
        match find_provider "free-ollama" with
        | Some provider -> (
            match fld "sourceUrl" provider with
            | Some url when String.trim url <> "" -> Some (String.trim url)
            | _ -> fld "capabilityCatalogUrl" provider)
        | None -> None)
  in
  match source_url with
  | None ->
      ( 501,
        Json.Object
          [ ( "error",
              Json.String
                "Free Ollama sync is not configured in the ococ \
                 backend: the public server-list source is not \
                 shipped with the front-end (FREE_OLLAMA_ENABLED is \
                 off in the original). Pass sourceUrl pointing at a \
                 server list to import it." ) ] )
  | Some source_url ->
      if not (is_http_url source_url) then
        ( 400,
          Json.Object
            [ ( "error",
                Json.String "sourceUrl must start with http:// or https://" )
            ] )
      else
        match
          curl_request ~meth:"GET" ~url:source_url
            ~headers:[ ("Accept", "application/json") ] ~body:None
            ~timeout_s:15 ~max_bytes:2097152
        with
        | Error message ->
            (502, Json.Object [ ("error", Json.String message) ])
        | Ok reply ->
            if reply.up_status < 200 || reply.up_status >= 300 then
              ( 502,
                Json.Object
                  [ ( "error",
                      Json.String
                        (Printf.sprintf
                           "Free Ollama source request failed (%d)"
                           reply.up_status) ) ] )
            else
              (match Json.parse reply.up_body with
               | Error _ ->
                   ( 502,
                     Json.Object
                       [ ( "error",
                           Json.String
                             "Free Ollama source is not valid JSON" ) ] )
               | Ok json ->
                   let servers =
                     match json with
                     | Json.Array items -> items
                     | _ ->
                         let from field =
                           match Json.find field json with
                           | Some (Json.Array items) -> items
                           | _ -> []
                         in
                         from "servers" @ from "data" @ from "items"
                   in
                   let minimum_tps =
                     let from fields =
                       List.find_map
                         (fun field ->
                           Option.bind (Json.find field json) Json.as_float)
                         fields
                     in
                     match
                       ( from [ "minimumTps"; "minTps"; "minimum_tps" ],
                         Option.bind (Json.find "minimumTps" body)
                           Json.as_float )
                     with
                     | _, Some value -> value
                     | Some value, None -> value
                     | None, None -> 0.
                   in
                   let server_url server =
                     List.find_map
                       (fun field ->
                         match fld field server with
                         | Some url when String.trim url <> "" ->
                             Some (trim_trailing_slash (String.trim url))
                         | _ -> None)
                       [ "baseUrl"; "url"; "endpoint"; "host"; "address" ]
                   in
                   let server_tps server =
                     List.find_map
                       (fun field ->
                         Option.bind (Json.find field server) Json.as_float)
                       [ "tps"; "tokensPerSecond"; "tokens_per_second";
                         "speed" ]
                   in
                   let parsed =
                     List.filter_map
                       (fun server ->
                         match server_url server with
                         | Some url when is_http_url url ->
                             Some (server, url, server_tps server)
                         | _ -> None)
                       servers
                   in
                   let total = List.length parsed in
                   let eligible =
                     List.filter
                       (fun (_server, _url, tps) ->
                         match tps with
                         | Some tps -> tps >= minimum_tps
                         | None -> minimum_tps <= 0.)
                       parsed
                   in
                   let filtered = total - List.length eligible in
                   (* cap the probe fan-out; the source list is
                      a demo directory, not a fleet inventory *)
                   let eligible =
                     List.filteri (fun index _ -> index < 50) eligible
                   in
                   let probe (server, url, _tps) =
                     let listed_models =
                       fld_arr "models" server
                       |> List.filter_map (function
                            | Json.String name
                              when String.trim name <> "" ->
                                Some (String.trim name)
                            | item ->
                                List.find_map
                                  (fun field -> fld field item)
                                  [ "id"; "name"; "model" ])
                       |> dedup_strings
                     in
                     let models =
                       if listed_models <> [] then listed_models
                       else
                         let target =
                           { rt_provider = None;
                             rt_group = None;
                             rt_base_url = url;
                             rt_keys = [];
                             rt_protocol = "openai";
                             rt_auth_type = "none";
                             rt_kind = "ollama" }
                         in
                         match fetch_models_upstream target with
                         | Ok (models, _) -> models
                         | Error _ -> []
                     in
                     if models = [] then None
                     else
                       let name =
                         match fld "name" server with
                         | Some name when String.trim name <> "" ->
                             String.trim name
                         | _ -> url
                       in
                       Some
                         (managed_group ~id:(slug_id name) ~name
                            ~base_url:url ~protocol:"openai"
                            ~auth_type:"none" ~models)
                   in
                   let groups =
                     parallel_map ~width:8 probe eligible
                     |> List.filter_map (fun group -> group)
                   in
                   if groups = [] then
                     ( 502,
                       Json.Object
                         [ ( "error",
                             Json.String
                               "Free Ollama source listed no eligible \
                                server with models" ) ] )
                   else
                     let existing = find_provider "free-ollama" in
                     let now =
                       Json.Number (Printf.sprintf "%.0f" (now_ms ()))
                     in
                     let all_models =
                       dedup_strings
                         (List.concat_map (fld_strings "models") groups)
                     in
                     let provider =
                       Json.Object
                         [ ("id", Json.String "free-ollama");
                           ("kind", Json.String "ollama");
                           ("name", Json.String "Free Ollama");
                           ( "serviceProvider",
                             Json.Object
                               [ ("id", Json.String "free-ollama");
                                 ("name", Json.String "Free Ollama") ] );
                           ( "baseUrl",
                             Json.String
                               (fld_default "baseUrl" ""
                                  (List.hd groups)) );
                           ("apiKey", Json.String "");
                           ("nativeModels", strings_json all_models);
                           ("modelAliases", Json.Array []);
                           ("channelMode", Json.String "advanced");
                           ("groups", Json.Array groups);
                           ("quotaUsd", Json.Null);
                           ("usedQuotaUsd", num_float 0.0);
                           ("stationType", Json.String "charity");
                           ("sourceUrl", Json.String source_url);
                           ( "createdAt",
                             match
                               Option.bind existing
                                 (Json.find "createdAt")
                             with
                             | Some stamp -> stamp
                             | None -> now );
                           ("updatedAt", now) ]
                     in
                     upsert_provider provider;
                     (match sync_relays () with
                      | Error message ->
                          (400, Json.Object [ ("error", Json.String message) ])
                      | Ok () ->
                          ( 200,
                            Json.Object
                              [ ( "data",
                                  Json.Object
                                    [ ("sourceUrl", Json.String source_url);
                                      ("minimumTps", num_float minimum_tps);
                                      ("totalServers", num_int total);
                                      ( "eligibleServers",
                                        num_int (List.length eligible) );
                                      ("filteredServers", num_int filtered);
                                      ( "importedGroups",
                                        num_int (List.length groups) );
                                      ( "importedModels",
                                        num_int (List.length all_models) );
                                      ( "settings",
                                        project_provider_public provider )
                                    ] ) ] )))

(* Refresh/import the omniroute-free relay. Body may carry
   [groups] (explicit topology: id/name/baseUrl/protocol/
   authType/apiKey/models) or [upstream]/[sourceUrl]/
   [baseUrl] for a single free group; with no body it
   refreshes the stored relay's groups. *)
let omniroute_import body =
  let finish provider ~upstream ~fetched ~imported_groups ~imported_models =
    upsert_provider provider;
    match sync_relays () with
    | Error message -> (400, Json.Object [ ("error", Json.String message) ])
    | Ok () ->
        ( 200,
          Json.Object
            [ ( "data",
                Json.Object
                  [ ("providerId", Json.String "omniroute-free");
                    ("upstream", Json.String upstream);
                    ("fetchedModels", num_int fetched);
                    ("importedGroups", num_int imported_groups);
                    ("importedModels", num_int imported_models);
                    ("settings", project_provider_public provider) ] ) ] )
  in
  let build_provider ~existing ~groups =
    let now = Json.Number (Printf.sprintf "%.0f" (now_ms ())) in
    let all_models =
      dedup_strings (List.concat_map (fld_strings "models") groups)
    in
    let base =
      Option.value existing ~default:(Json.Object [])
    in
    base
    |> set_fld "id" (Json.String "omniroute-free")
    |> set_fld "kind"
         (Json.String (fld_default "kind" "responsesRelay" base))
    |> set_fld "name"
         (Json.String (fld_default "name" "CodexUltraFree" base))
    |> set_fld "baseUrl"
         (Json.String
            (match fld "baseUrl" base with
             | Some url when url <> "" -> url
             | _ -> (
                 match groups with
                 | first :: _ -> fld_default "baseUrl" "" first
                 | [] -> "")))
    |> set_fld "nativeModels" (strings_json all_models)
    |> set_fld "channelMode" (Json.String "advanced")
    |> set_fld "groups" (Json.Array groups)
    |> set_fld "createdAt"
         (Option.value (Json.find "createdAt" base) ~default:now)
    |> set_fld "updatedAt" now
    |> remove_fld "trashedAt"
  in
  let existing = find_provider "omniroute-free" in
  let group_inputs = fld_arr "groups" body in
  let upstream_input =
    List.find_map
      (fun field ->
        match fld field body with
        | Some url when String.trim url <> "" -> Some (String.trim url)
        | _ -> None)
      [ "upstream"; "sourceUrl"; "baseUrl" ]
  in
  if group_inputs <> [] then
    (* explicit topology import (incl. a d2api group) *)
    let probe input =
      let id =
        match fld "id" input with
        | Some id when String.trim id <> "" -> String.trim id
        | _ -> slug_id (fld_default "name" "group" input)
      in
      let name = fld_default "name" id input in
      let base_url = String.trim (fld_default "baseUrl" "" input) in
      let protocol =
        normalize_protocol
          (fld_default "protocol"
             (fld_default "responseProtocol" "openai" input)
             input)
      in
      let auth_type = fld_default "authType" "none" input in
      let api_key = String.trim (fld_default "apiKey" "" input) in
      let listed = dedup_strings (fld_strings "models" input) in
      let models =
        if listed <> [] then listed
        else if base_url = "" then []
        else
          let target =
            { rt_provider = None;
              rt_group = None;
              rt_base_url = base_url;
              rt_keys = (if api_key = "" then [] else [ api_key ]);
              rt_protocol = protocol;
              rt_auth_type = auth_type;
              rt_kind = "responsesRelay" }
          in
          match fetch_models_upstream target with
          | Ok (models, _) -> models
          | Error _ -> []
      in
      if models = [] then None
      else
        let group =
          managed_group ~id ~name ~base_url ~protocol ~auth_type ~models
        in
        let group =
          if api_key = "" then group
          else set_fld "keys" (strings_json [ api_key ]) group
        in
        Some group
    in
    let groups =
      parallel_map ~width:8 probe group_inputs
      |> List.filter_map (fun group -> group)
    in
    if groups = [] then
      ( 502,
        Json.Object
          [ ( "error",
              Json.String
                "CodexUltraFree import: no supplied group returned \
                 models" ) ] )
    else
      let fetched =
        List.fold_left
          (fun acc group -> acc + List.length (fld_strings "models" group))
          0 groups
      in
      let provider = build_provider ~existing ~groups in
      finish provider
        ~upstream:
          (Option.value upstream_input
             ~default:(fld_default "baseUrl" "" provider))
        ~fetched ~imported_groups:(List.length groups)
        ~imported_models:
          (List.length (fld_strings "nativeModels" provider))
  else
    match (existing, upstream_input) with
    | None, None ->
        ( 501,
          Json.Object
            [ ( "error",
                Json.String
                  "CodexUltraFree sync is not configured in the ococ \
                   backend: the omniroute-free upstream definition \
                   is not shipped with the front-end, and no stored \
                   omniroute-free relay exists to refresh. Import it \
                   once with an explicit groups/upstream definition \
                   (d2api group included), then sync refreshes it." )
            ] )
    | None, Some upstream ->
        (* single free group from an explicit upstream; the
           group id is the free-compaction default *)
        let target =
          { rt_provider = None;
            rt_group = None;
            rt_base_url = upstream;
            rt_keys = [];
            rt_protocol =
              normalize_protocol
                (fld_default "protocol" "openai" body);
            rt_auth_type = fld_default "authType" "none" body;
            rt_kind = "responsesRelay" }
        in
        (match fetch_models_upstream target with
         | Error (message, _) ->
             (502, Json.Object [ ("error", Json.String message) ])
         | Ok (models, _) ->
             let group =
               managed_group ~id:"opencode-free" ~name:"opencode-free"
                 ~base_url:upstream ~protocol:target.rt_protocol
                 ~auth_type:target.rt_auth_type ~models
             in
             let provider = build_provider ~existing:None ~groups:[ group ] in
             finish provider ~upstream ~fetched:(List.length models)
               ~imported_groups:1 ~imported_models:(List.length models))
    | Some provider, _ ->
        (* refresh stored groups from their own baseUrls;
           a group that fails keeps its stored models, all
           failing is an explicit error, never a fake sync *)
        let groups = fld_arr "groups" provider in
        let text_groups =
          List.filter
            (fun group ->
              fld "status" group <> Some "disabled"
              && fld_default "kind" "text" group <> "image")
            groups
        in
        let results =
          parallel_map ~width:8
            (fun group -> (group, refresh_group_models provider group))
            text_groups
        in
        let refreshed =
          List.filter_map
            (fun (_group, result) ->
              match result with Ok (group, models) -> Some (group, models) | Error _ -> None)
            results
        in
        if refreshed = [] then
          let detail =
            List.find_map
              (fun (_group, result) ->
                match result with Error message -> Some message | Ok _ -> None)
              results
            |> Option.value ~default:"no enabled text groups"
          in
          ( 502,
            Json.Object
              [ ( "error",
                  Json.String
                    ("CodexUltraFree sync failed for every group: "
                     ^ detail) ) ] )
        else
          let refreshed_by_id =
            List.map
              (fun (group, models) -> (fld_default "id" "" group, (group, models)))
              refreshed
          in
          let next_groups =
            List.map
              (fun group ->
                match
                  List.assoc_opt (fld_default "id" "" group) refreshed_by_id
                with
                | Some (refreshed_group, _) -> refreshed_group
                | None -> group)
              groups
          in
          let fetched =
            List.fold_left
              (fun acc (_group, models) -> acc + List.length models)
              0 refreshed
          in
          let next = build_provider ~existing:(Some provider) ~groups:next_groups in
          finish next
            ~upstream:
              (Option.value upstream_input
                 ~default:(fld_default "baseUrl" "" next))
            ~fetched ~imported_groups:(List.length refreshed)
            ~imported_models:
              (List.length (fld_strings "nativeModels" next))

(* d2api (duck route) import: upsert the d2api group on
   the omniroute-free relay from an explicit baseUrl, or
   refresh the stored d2api group when no baseUrl is
   given. No stored group and no baseUrl is the explicit
   501 (the duck upstream is not shipped in the repo). *)
let d2api_import body =
  let existing = find_provider "omniroute-free" in
  let stored_group =
    Option.bind existing (fun provider ->
        List.find_opt
          (fun group -> fld "id" group = Some "d2api")
          (fld_arr "groups" provider))
  in
  let base_url_input =
    List.find_map
      (fun field ->
        match fld field body with
        | Some url when String.trim url <> "" -> Some (String.trim url)
        | _ -> None)
      [ "baseUrl"; "upstream"; "sourceUrl" ]
  in
  match (base_url_input, stored_group) with
  | None, None ->
      ( 501,
        Json.Object
          [ ( "error",
              Json.String
                "d2api import is not configured in the ococ backend: \
                 the duck-route upstream is not shipped with the \
                 front-end and no stored d2api group exists. Pass \
                 baseUrl (and apiKey/protocol if needed) to import \
                 it." ) ] )
  | _ ->
      let protocol =
        normalize_protocol
          (fld_default "protocol"
             (match stored_group with
              | Some group ->
                  fld_default "responseProtocol" "openai" group
              | None -> "openai")
             body)
      in
      let auth_type =
        fld_default "authType"
          (match stored_group with
           | Some group -> fld_default "authType" "none" group
           | None -> "none")
          body
      in
      let api_key = String.trim (fld_default "apiKey" "" body) in
      let listed = dedup_strings (fld_strings "models" body) in
      let base_url =
        Option.value base_url_input
          ~default:
            (match stored_group with
             | Some group -> fld_default "baseUrl" "" group
             | None -> "")
      in
      let models_result =
        if listed <> [] then Ok listed
        else if base_url_input <> None then
          let target =
            { rt_provider = None;
              rt_group = None;
              rt_base_url = base_url;
              rt_keys = (if api_key = "" then [] else [ api_key ]);
              rt_protocol = protocol;
              rt_auth_type = auth_type;
              rt_kind = "responsesRelay" }
          in
          Result.map fst (fetch_models_upstream target)
          |> Result.map_error fst
        else
          (* refresh stored group through the store resolver
             so its stored key/baseUrl are used *)
          match (existing, stored_group) with
          | Some provider, Some group -> (
              match refresh_group_models provider group with
              | Ok (_group, models) -> Ok models
              | Error message -> Error message)
          | _ -> Error "d2api group not found"
      in
      (match models_result with
       | Error message ->
           (502, Json.Object [ ("error", Json.String message) ])
       | Ok models ->
           let group =
             match stored_group with
             | Some group when base_url_input = None ->
                 set_fld "models" (strings_json models) group
             | _ ->
                 let group =
                   managed_group ~id:"d2api" ~name:"d2api" ~base_url
                     ~protocol ~auth_type ~models
                 in
                 if api_key = "" then group
                 else set_fld "keys" (strings_json [ api_key ]) group
           in
           let groups =
             match existing with
             | Some provider ->
                 let groups = fld_arr "groups" provider in
                 if
                   List.exists
                     (fun entry -> fld "id" entry = Some "d2api")
                     groups
                 then
                   List.map
                     (fun entry ->
                       if fld "id" entry = Some "d2api" then group
                       else entry)
                     groups
                 else groups @ [ group ]
             | None -> [ group ]
           in
           (* reuse the omniroute finish shape via a direct
              upsert so counts describe this import *)
           let now = Json.Number (Printf.sprintf "%.0f" (now_ms ())) in
           let all_models =
             dedup_strings
               (List.concat_map (fld_strings "models") groups)
           in
           let base = Option.value existing ~default:(Json.Object []) in
           let provider =
             base
             |> set_fld "id" (Json.String "omniroute-free")
             |> set_fld "kind"
                  (Json.String (fld_default "kind" "responsesRelay" base))
             |> set_fld "name"
                  (Json.String (fld_default "name" "CodexUltraFree" base))
             |> set_fld "baseUrl"
                  (Json.String
                     (match fld "baseUrl" base with
                      | Some url when url <> "" -> url
                      | _ -> base_url))
             |> set_fld "nativeModels" (strings_json all_models)
             |> set_fld "channelMode" (Json.String "advanced")
             |> set_fld "groups" (Json.Array groups)
             |> set_fld "createdAt"
                  (Option.value (Json.find "createdAt" base) ~default:now)
             |> set_fld "updatedAt" now
             |> remove_fld "trashedAt"
           in
           upsert_provider provider;
           (match sync_relays () with
            | Error message ->
                (400, Json.Object [ ("error", Json.String message) ])
            | Ok () ->
                ( 200,
                  Json.Object
                    [ ( "data",
                        Json.Object
                          [ ("providerId", Json.String "omniroute-free");
                            ("groupId", Json.String "d2api");
                            ("upstream", Json.String base_url);
                            ("fetchedModels", num_int (List.length models));
                            ("importedGroups", num_int 1);
                            ( "importedModels",
                              num_int (List.length models) );
                            ( "settings",
                              project_provider_public provider ) ] ) ] )))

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
type entry_pricing = {
  p_usd : float option;
  p_costs : (Web_price.currency * float) list;
  p_breakdown : (float * float * float * float) option;
      (* input, cachedInput, cacheWrite, output *)
}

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
  (* full resolved pricing memo, keyed by (price-book,
     cxu.json providers) identity: both identities change
     exactly when their stamp-checked caches reload, so a
     hit is never stale (q85: price-book misses used to
     re-stat cxu.json per entry per aggregation) *)
  mutable gw_pricing :
    (Web_price.store * Json.t list * entry_pricing) option;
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
    gw_price = None; gw_pricing = None }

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

(* One pricing context per aggregation/request: the
   cxu.json stamp check (Unix.stat) happens once here,
   not once per log entry. *)
type pricing_ctx = {
  pc_prices : Web_price.store;
  pc_providers : Json.t list;
}

let pricing_ctx prices =
  { pc_prices = prices; pc_providers = store_providers_cached () }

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
let resolve_model_rate providers provider_id group_id model =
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

let model_rates_cost ctx entry ~uncached ~cached_read
    ~cache_write ~output =
  match
    resolve_model_rate ctx.pc_providers entry.gw_provider
      entry.gw_group entry.gw_model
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

let entry_cost_uncached ctx entry =
  let prices = ctx.pc_prices in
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
        model_rates_cost ctx entry ~uncached ~cached_read
          ~cache_write ~output
      with
      | Some pricing -> pricing
      | None -> (
          match entry.gw_cost_usd with
          | Some recorded ->
              { p_usd = Some recorded;
                p_costs = [ (Web_price.USD, recorded) ];
                p_breakdown = None }
          | None -> unpriced))

let entry_cost ctx entry =
  match entry.gw_pricing with
  | Some (prices, providers, pricing)
    when prices == ctx.pc_prices && providers == ctx.pc_providers
    ->
      pricing
  | _ ->
      let pricing = entry_cost_uncached ctx entry in
      entry.gw_pricing <-
        Some (ctx.pc_prices, ctx.pc_providers, pricing);
      pricing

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

let bucket_add ctx bucket entry =
  bucket_add_pricing bucket entry (entry_cost ctx entry)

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

let bucket_of_entries ctx entries =
  let bucket = empty_bucket () in
  List.iter (bucket_add ctx bucket) entries;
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
  let ctx = pricing_ctx (Web_price.load_cached ()) in
  fold_groups ~dimension ~days
    (fun _ ->
      { p_total_ms = 0.; p_count = 0; p_bucket = empty_bucket () })
    (fun acc entry ->
      acc.p_total_ms <- acc.p_total_ms +. entry.gw_ms;
      acc.p_count <- acc.p_count + 1;
      bucket_add ctx acc.p_bucket entry)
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
  let ctx = pricing_ctx (Web_price.load_cached ()) in
  let record index entry =
    let at = entry_at entry in
    let input =
      max entry.gw_input (entry.gw_cached_read +. entry.gw_cache_write)
    in
    let pricing = entry_cost ctx entry in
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
  let ctx = pricing_ctx (Web_price.load_cached ()) in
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
      let pricing = entry_cost ctx entry in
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
  let ctx = pricing_ctx (Web_price.load_cached ()) in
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
          bucket_add ctx buckets.(!index) entry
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
  let ctx = pricing_ctx (Web_price.load_cached ()) in
  fold_groups ~dimension ~days
    (fun entry -> (entry.gw_provider, empty_bucket ()))
    (fun (_, bucket) entry -> bucket_add ctx bucket entry)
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
  let ctx = pricing_ctx (Web_price.load_cached ()) in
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
            bucket_add ctx buckets.(index) entry)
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
          bucket_add ctx bucket entry)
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
  | _ -> enrich (bucket_of_entries ctx entries)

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

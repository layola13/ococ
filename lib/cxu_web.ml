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
   presence. Auth is the serve auth (checked by caller for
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

let enabled () =
  match Json.find "enabled" (state ()) with
  | Some (Json.Bool true) -> true
  | _ -> false

let port () =
  match Json.find "port" (state ()) with
  | Some value -> Option.value (Json.as_int value) ~default:4096
  | None -> 4096

let asset_path () =
  match Sys.getenv_opt "CXU_WEB_ASSET" with
  | Some path when path <> "" -> path
  | _ ->
      Filename.concat (config_dir ())
        "plugins/cxu-web/assets/index.html"

(* Strip secret-bearing fields recursively before the relay
   store leaves the process. *)
let rec sanitize = function
  | Json.Object fields ->
      let has_key =
        List.exists
          (fun (name, value) ->
            List.mem (String.lowercase_ascii name)
              [ "apikey"; "api_key"; "key"; "keys" ]
            && value <> Json.Null && value <> Json.String ""
            && value <> Json.Array [])
          fields
      in
      Json.Object
        ((if has_key then [ ("hasKey", Json.Bool true) ] else [])
        @ List.filter_map
           (fun (name, value) ->
             let lower = String.lowercase_ascii name in
             if
               List.mem lower
                 [ "apikey"; "api_key"; "key"; "keys"; "secret";
                   "token"; "password"; "authorization" ]
             then None
             else Some (name, sanitize value))
           fields)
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
  try
    let ic =
      Unix.open_process_args_in argv.(0) argv
    in
    let buf = Buffer.create 4096 in
    (try
       while true do
         Buffer.add_channel buf ic 4096
       done
     with End_of_file -> ());
    ignore (Unix.close_process_in ic);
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

let settings_json () = state ()

let save_settings body =
  try
    let incoming =
      match Json.parse body with Ok json -> json | Error _ -> Json.Null
    in
    let current =
      match state () with Json.Object f -> f | _ -> []
    in
    let merged =
      match incoming with
      | Json.Object fields ->
          let allowed =
            List.filter
              (fun (name, _) ->
                List.mem name
                  [ "theme"; "lang"; "splitview"; "enabled"; "port";
                    "rightPanel"; "tab" ])
              fields
          in
          Json.Object
            (List.filter
               (fun (name, _) ->
                 not (List.mem_assoc name allowed))
               current
            @ allowed)
      | _ -> Json.Object current
    in
    let dir = config_dir () in
    (try Unix.mkdir dir 0o755 with _ -> ());
    let oc = open_out_bin (state_path ()) in
    output_string oc (Json.to_string merged);
    close_out oc;
    merged
  with exn ->
    Json.Object [ ("error", Json.String (Printexc.to_string exn)) ]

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
     more than [upload_max_total_bytes] (256MiB), the
     oldest (mtime, then name) are evicted first.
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

let cleanup_uploads ?(dir = upload_dir ())
    ?(now = Unix.gettimeofday ())
    ?(ttl_seconds = upload_ttl_seconds)
    ?(max_total_bytes = upload_max_total_bytes) ?(keep = []) ()
    =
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
         (fun total (name, path, _mtime, size) ->
           if total <= max_total_bytes || List.mem name keep
           then total
           else if try_remove path then total - size
           else total)
         total oldest_first);
    !removed
  with _ -> 0

let store_upload ?ttl_seconds ?max_total_bytes ?now ~name ~body () =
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
                 ?now ~keep:[ path ] ());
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

(* Returns (status, content_type, body). Caller checks serve
   auth for api paths before calling. *)
let handle ~method_ ~path ~query ~body =
  if not (enabled ()) then None
  else if path = "/cxu-web" || path = "/cxu-web/" then
    match read_file (asset_path ()) with
    | Some html -> Some (200, "text/html; charset=utf-8", html)
    | None ->
        Some
          ( 404,
            "text/plain; charset=utf-8",
            "cxu-web front-end asset not installed: install \
             cxu-web-plugin-*.tgz into \
             ~/.config/opencode/plugins/cxu-web" )
  else if path = "/cxu-web/api/relay" && method_ = "GET" then
    Some (200, "application/json", Json.to_string (relay_json ()))
  else if path = "/cxu-web/api/git/status" && method_ = "GET" then
    Some (200, "application/json", Json.to_string (git_json ()))
  else if path = "/cxu-web/api/git/diff" && method_ = "GET" then
    Some (200, "text/plain; charset=utf-8", git_diff ())
  else if path = "/cxu-web/api/settings" && method_ = "GET" then
    Some (200, "application/json", Json.to_string (settings_json ()))
  else if path = "/cxu-web/api/settings" && method_ = "POST" then
    Some
      (200, "application/json", Json.to_string (save_settings body))
  else if path = "/cxu-web/api/terminal/upload" && method_ = "POST"
  then
    let status, json = upload_json ~query ~body in
    Some (status, "application/json", Json.to_string json)
  else if path = "/cxu-web/api/status" && method_ = "GET" then
    Some
      ( 200,
        "application/json",
        Json.to_string
          (Json.Object
             [ ("enabled", Json.Bool true);
               ("port", Json.Number (string_of_int (port ())));
               ( "webContainer",
                 Json.Bool (Image_web_preview.is_web_container ()) ) ])
      )
  else None

let is_api_path path =
  let prefix = "/cxu-web/api/" in
  String.length path >= String.length prefix
  && String.sub path 0 (String.length prefix) = prefix

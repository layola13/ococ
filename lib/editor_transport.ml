(* par718 leg 2: editor-context transport (packages/tui/src/
   context/editor.ts + editor.ts discoverEditorConnection +
   editor-zed.ts in opencode v2.6.6, source read as text only).

   The original EditorContextProvider: resolve a connection (env
   port CLAUDE_CODE_SSE_PORT / OPENCODE_EDITOR_SSE_PORT first, else
   the ~/.claude/ide/*.lock discovery), open a websocket MCP
   client (initialize 2025-11-25, notifications/initialized,
   selection_changed / at_mentioned notifications), reconnect with
   1s..10s exponential backoff; with no connection inside a Zed
   terminal, poll the Zed sqlite db every 1s for the active
   editor selection. Events land in a queue the TUI drains on its
   idle tick; selection state itself lives in Editor_context. *)

type connection = {
  url : string;
  port : int;
  auth_token : string option;
  source : string;
}

type mention = { file_path : string; line_start : int; line_end : int }

type server_info = {
  protocol_version : string option;
  server_name : string option;
  server_version : string option;
}

type status = Disabled | Connecting | Connected

type event =
  | Selection_changed of Editor_context.selection option
  | Mention of mention
  | Server of server_info
  | Status of status

(* --- path helpers (node:path resolve/relative, POSIX form; the
   editor lock files and Zed db carry POSIX paths on the platforms
   that produce them) --- *)

let normalize_path path =
  let absolute = String.length path > 0 && path.[0] = '/' in
  let parts =
    List.fold_left
      (fun acc part ->
        match part with
        | "" | "." -> acc
        | ".." -> ( match acc with [] -> if absolute then [] else [ ".." ] | _ :: rest -> rest)
        | part -> part :: acc)
      []
      (String.split_on_char '/' path)
  in
  let joined = String.concat "/" (List.rev parts) in
  if absolute then "/" ^ joined else if joined = "" then "." else joined

let resolve_path ~cwd path =
  if String.length path > 0 && path.[0] = '/' then normalize_path path
  else normalize_path (cwd ^ "/" ^ path)

(* editor.ts contains / editor-zed.ts pathContains: parent contains
   child when the relative path is empty or does not escape. *)
let path_contains ~parent ~child =
  let parent = normalize_path parent in
  let child = normalize_path child in
  parent = child
  || (String.length child > String.length parent
      && String.sub child 0 (String.length parent) = parent
      && (parent = "/" || child.[String.length parent] = '/'))

(* --- connection discovery (editor.ts discoverEditorConnection +
   context/editor.ts resolveEditorConnection) --- *)

let read_file_opt path =
  try
    let channel = open_in_bin path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr channel)
      (fun () ->
        let len = in_channel_length channel in
        Some (really_input_string channel len))
  with _ -> None

let lock_connection ~directory ~port ~mtime json =
  let transport_ok =
    match Json.find "transport" json with
    | None -> true
    | Some (Json.String "ws") -> true
    | Some _ -> false
  in
  if not transport_ok then None
  else
    let folders =
      match Json.find "workspaceFolders" json with
      | Some (Json.Array items) -> List.filter_map Json.as_string items
      | _ -> []
    in
    let score =
      List.fold_left
        (fun best folder ->
          let resolved = normalize_path folder in
          if path_contains ~parent:resolved ~child:directory then
            max best (String.length resolved)
          else best)
        0 folders
    in
    if score = 0 then None
    else
      Some
        ( score,
          mtime,
          {
            url = Printf.sprintf "ws://127.0.0.1:%d" port;
            port;
            auth_token =
              Option.bind (Json.find "authToken" json) Json.as_string;
            source = Printf.sprintf "lock:%d" port;
          } )

let discover_lock_connection ~home ~directory =
  let root = home ^ "/.claude/ide" in
  let entries = try Sys.readdir root with _ -> [||] in
  let candidates =
    Array.to_list entries
    |> List.filter_map (fun entry ->
           if not (Filename.check_suffix entry ".lock") then None
           else
             let stem = Filename.chop_suffix entry ".lock" in
             match int_of_string_opt stem with
             | Some port when port > 0 && port <= 65535 ->
                 let file = root ^ "/" ^ entry in
                 let mtime =
                   try (Unix.stat file).Unix.st_mtime with _ -> 0.
                 in
                 Option.bind (read_file_opt file) (fun text ->
                     match Json.parse text with
                     | Ok json -> lock_connection ~directory ~port ~mtime json
                     | Error _ -> None)
             | _ -> None)
  in
  match
    List.sort
      (fun (score_a, mtime_a, _) (score_b, mtime_b, _) ->
        if score_a <> score_b then compare score_b score_a
        else compare mtime_b mtime_a)
      candidates
  with
  | (_, _, connection) :: _ -> Some connection
  | [] -> None

let resolve_connection ~home ~directory ~port =
  match port with
  | Some port ->
      Some
        {
          url = Printf.sprintf "ws://127.0.0.1:%d" port;
          port;
          auth_token = None;
          source = Printf.sprintf "env:%d" port;
        }
  | None -> discover_lock_connection ~home ~directory

(* context/editor.ts zedTerminal *)
let zed_terminal getenv =
  getenv "ZED_TERM" = Some "true"
  ||
  match getenv "TERM_PROGRAM" with
  | Some value -> String.lowercase_ascii value = "zed"
  | None -> false

(* context/editor.ts scheduleReconnect: attempt counts up from 1,
   delay min(1000 * 2^(attempt-1), 10000) ms. *)
let reconnect_delay_ms attempt =
  let shift = min (max (attempt - 1) 0) 4 in
  min (1000 lsl shift) 10_000

(* autocomplete.tsx normalizeMentionPath + createFilePart filename:
   relative to the directory when inside it, else absolute;
   #lineStart[-lineEnd] suffix. *)
let mention_filename ~directory mention =
  let absolute = resolve_path ~cwd:directory mention.file_path in
  let base = normalize_path directory in
  let display =
    if path_contains ~parent:base ~child:absolute && absolute <> base then
      String.sub absolute (String.length base + 1)
        (String.length absolute - String.length base - 1)
    else absolute
  in
  if mention.line_end = mention.line_start then
    Printf.sprintf "%s#%d" display mention.line_start
  else Printf.sprintf "%s#%d-%d" display mention.line_start mention.line_end

(* --- websocket MCP client messages (context/editor.ts) --- *)

let mcp_protocol_version = "2025-11-25"

type client = {
  mutable request_id : int;
  mutable pending : (int * string) list;
}

let make_client () = { request_id = 0; pending = [] }

let request_payload client method_ params =
  client.request_id <- client.request_id + 1;
  client.pending <- (client.request_id, method_) :: client.pending;
  Json.to_string
    (Json.Object
       [
         ("jsonrpc", Json.String "2.0");
         ("id", Json.Number (string_of_int client.request_id));
         ("method", Json.String method_);
         ("params", params);
       ])

(* on open: request initialize, capabilities {}, clientInfo
   opencode 0.0.0 *)
let initialize_payload client =
  request_payload client "initialize"
    (Json.Object
       [
         ("protocolVersion", Json.String mcp_protocol_version);
         ("capabilities", Json.Object []);
         ( "clientInfo",
           Json.Object
             [ ("name", Json.String "opencode"); ("version", Json.String "0.0.0") ] );
       ])

let initialized_payload =
  Json.to_string
    (Json.Object
       [ ("jsonrpc", Json.String "2.0"); ("method", Json.String "notifications/initialized") ])

let mention_of_json json =
  match
    ( Option.bind (Json.find "filePath" json) Json.as_string,
      Option.bind (Json.find "lineStart" json) Json.as_int,
      Option.bind (Json.find "lineEnd" json) Json.as_int )
  with
  | Some file_path, Some line_start, Some line_end ->
      Some { file_path; line_start; line_end }
  | _ -> None

let server_info_of_json json =
  let optional_string key =
    match Json.find key json with
    | None -> Some None
    | Some (Json.String value) -> Some (Some value)
    | Some _ -> None
  in
  match optional_string "protocolVersion" with
  | None -> None
  | Some protocol_version -> (
      match Json.find "serverInfo" json with
      | None ->
          Some { protocol_version; server_name = None; server_version = None }
      | Some (Json.Object _ as info) -> (
          let name =
            match Json.find "name" info with
            | None -> Some None
            | Some (Json.String value) -> Some (Some value)
            | Some _ -> None
          in
          let version =
            match Json.find "version" info with
            | None -> Some None
            | Some (Json.String value) -> Some (Some value)
            | Some _ -> None
          in
          match (name, version) with
          | Some server_name, Some server_version ->
              Some { protocol_version; server_name; server_version }
          | _ -> None)
      | Some _ -> None)

(* JsonRpcMessageSchema: id number|string|null, method string,
   error {code?, message?}; a field of the wrong type fails the
   whole decode and the message is dropped. *)
let message_shape_ok json =
  let id_ok =
    match Json.find "id" json with
    | None | Some Json.Null | Some (Json.String _) -> true
    | Some (Json.Number _) -> true
    | Some _ -> false
  in
  let method_ok =
    match Json.find "method" json with
    | None | Some (Json.String _) -> true
    | Some _ -> false
  in
  let error_ok =
    match Json.find "error" json with
    | None -> true
    | Some (Json.Object _ as error) ->
        (match Json.find "code" error with
         | None | Some (Json.Number _) -> true
         | Some _ -> false)
        &&
        (match Json.find "message" error with
         | None | Some (Json.String _) -> true
         | Some _ -> false)
    | Some _ -> false
  in
  id_ok && method_ok && error_ok

(* One inbound text frame -> events + optional reply payload,
   in the original's dispatch order: selection_changed, then
   at_mentioned, then a numeric-id response to a pending request
   (error responses drop, initialize success answers
   notifications/initialized). A notification whose params fail
   to decode falls through to the id dispatch. *)
let handle_message client text =
  match Json.parse text with
  | Error _ -> ([], None)
  | Ok (Json.Object _ as json) when message_shape_ok json -> (
      let method_ = Option.bind (Json.find "method" json) Json.as_string in
      let params = Json.find "params" json in
      let selection =
        if method_ = Some "selection_changed" then
          Option.bind params Editor_context.selection_of_json
        else None
      in
      match selection with
      | Some selection ->
          ([ Selection_changed (Some { selection with source = Some "websocket" }) ], None)
      | None -> (
          let mention =
            if method_ = Some "at_mentioned" then
              Option.bind params mention_of_json
            else None
          in
          match mention with
          | Some mention -> ([ Mention mention ], None)
          | None -> (
              match Json.find "id" json with
              | Some (Json.Number _) as id_json -> (
                  match Option.bind id_json Json.as_int with
                  | None -> ([], None)
                  | Some id -> (
                      match List.assoc_opt id client.pending with
                      | None -> ([], None)
                      | Some pending_method ->
                          client.pending <-
                            List.filter (fun (key, _) -> key <> id) client.pending;
                          if Json.find "error" json <> None then ([], None)
                          else if pending_method = "initialize" then
                            match
                              Option.bind (Json.find "result" json)
                                server_info_of_json
                            with
                            | Some info -> ([ Server info ], Some initialized_payload)
                            | None -> ([], None)
                          else ([], None)))
              | _ -> ([], None))))
  | Ok _ -> ([], None)

(* --- Zed polling (editor-zed.ts) --- *)

type zed_result =
  | Zed_selection of Editor_context.selection
  | Zed_empty
  | Zed_unavailable

(* resolveZedDbPath: OPENCODE_ZED_DB, macOS, Linux candidates,
   first existing file *)
let zed_db_candidates ~getenv ~home =
  List.filter_map
    (fun item -> item)
    [
      getenv "OPENCODE_ZED_DB";
      Some (home ^ "/Library/Application Support/Zed/db/0-stable/db.sqlite");
      Some (home ^ "/.local/share/zed/db/0-stable/db.sqlite");
    ]

let resolve_zed_db_path ~getenv ~home ~is_file =
  List.find_opt
    (fun candidate -> candidate <> "" && is_file candidate)
    (zed_db_candidates ~getenv ~home)

let is_regular_file path =
  try (Unix.stat path).Unix.st_kind = Unix.S_REG with _ -> false

(* zedWorkspacePaths: JSON array of strings, else newline split *)
let zed_workspace_paths value =
  match value with
  | None -> []
  | Some text -> (
      match Json.parse text with
      | Ok (Json.Array items) -> List.filter_map Json.as_string items
      | _ ->
          String.split_on_char '\n' text
          |> List.map (fun line ->
                 if String.length line > 0 && line.[String.length line - 1] = '\r'
                 then String.sub line 0 (String.length line - 1)
                 else line)
          |> List.filter (fun line -> line <> ""))

(* scoreZedWorkspace: longest containing workspace path, else 0 *)
let score_zed_workspace ~workspace_paths ~cwd =
  List.fold_left
    (fun score item ->
      let resolved = resolve_path ~cwd item in
      if path_contains ~parent:resolved ~child:(normalize_path cwd) then
        max score (String.length resolved)
      else score)
    0
    (zed_workspace_paths workspace_paths)

type zed_editor_row = {
  item_kind : string;
  editor_id : int option;
  workspace_id : int;
  workspace_paths : string option;
  timestamp : string;
  buffer_path : string option;
}

(* queryZedActiveEditor classification over decoded rows: no
   scorable workspace -> empty; the winning row not an Editor ->
   unavailable; Editor without editor_id -> empty. [raw_count]
   with zero decoded rows -> unavailable. *)
let zed_active_row ~raw_count ~rows ~cwd =
  if raw_count > 0 && rows = [] then `Unavailable
  else
    let scored =
      List.filter_map
        (fun row ->
          let score =
            score_zed_workspace ~workspace_paths:row.workspace_paths ~cwd
          in
          if score > 0 then Some (score, row) else None)
        rows
    in
    match
      List.sort
        (fun (score_a, row_a) (score_b, row_b) ->
          if score_a <> score_b then compare score_b score_a
          else compare row_b.timestamp row_a.timestamp)
        scored
    with
    | [] -> `Empty
    | (_, row) :: _ ->
        if row.item_kind <> "Editor" then `Unavailable
        else if row.editor_id = None then `Empty
        else `Row row

(* UTF-8 walk: code point at byte offset -> (byte length,
   UTF-16 unit length). Invalid bytes count as one unit, the
   JS string the original indexes is UTF-16. *)
let utf8_step text index =
  let byte = Char.code text.[index] in
  if byte < 0x80 then (1, 1)
  else if byte < 0xe0 then (2, 1)
  else if byte < 0xf0 then (3, 1)
  else (4, 2)

(* utf8ByteOffsetToStringIndex, returned as a byte offset into
   the OCaml string (the slice is the same text); a byte offset
   landing inside a code point rounds up past it, like the
   original. *)
let utf8_byte_offset_to_index text byte_offset =
  if byte_offset <= 0 then 0
  else
    let len = String.length text in
    let rec go index bytes =
      if index >= len then len
      else
        let step, _ = utf8_step text index in
        let step = min step (len - index) in
        let bytes = bytes + step in
        if bytes >= byte_offset then index + step else go (index + step) bytes
    in
    go 0 0

(* offsetsToSelection: 1-based line, character is the UTF-16
   unit offset from the line start + 1 *)
let offsets_to_selection text start_offset end_offset =
  let len = String.length text in
  let start_offset = max 0 (min start_offset len) in
  let end_offset = max 0 (min end_offset len) in
  let position_of offset =
    let line = ref 1 in
    let line_start = ref 0 in
    for index = 0 to offset - 1 do
      if text.[index] = '\n' then begin
        incr line;
        line_start := index + 1
      end
    done;
    let units = ref 0 in
    let index = ref !line_start in
    while !index < offset do
      let step, unit = utf8_step text !index in
      units := !units + unit;
      index := !index + min step (offset - !index)
    done;
    { Editor_context.line = !line; character = !units + 1 }
  in
  (position_of start_offset, position_of end_offset)

(* resolveZedSelection range building: normalize + sort byte
   ranges, slice the buffer text, convert offsets *)
let zed_selection_of ~file_path ~contents ~byte_ranges =
  let ranges =
    byte_ranges
    |> List.map (fun (start, end_) -> (min start end_, max start end_))
    |> List.sort (fun (a_start, a_end) (b_start, b_end) ->
           if a_start <> b_start then compare a_start b_start
           else compare a_end b_end)
    |> List.map (fun (start, end_) ->
           let start_offset = utf8_byte_offset_to_index contents start in
           let end_offset = utf8_byte_offset_to_index contents end_ in
           let start_pos, end_pos =
             offsets_to_selection contents start_offset end_offset
           in
           {
             Editor_context.text =
               String.sub contents start_offset (end_offset - start_offset);
             start = start_pos;
             end_ = end_pos;
           })
  in
  { Editor_context.file_path; source = Some "zed"; ranges }

(* The Zed db is read through the sqlite3 CLI (the same backend
   choice as Sqlite_store; bundled beside the executable on
   Windows/Android, system elsewhere), readonly, JSON rows. *)
let sqlite3_program () =
  let beside =
    Filename.concat (Filename.dirname Sys.executable_name) "sqlite3"
  in
  let beside_exe = beside ^ ".exe" in
  if is_regular_file beside then beside
  else if is_regular_file beside_exe then beside_exe
  else "sqlite3"

let query_sqlite_json ~db_path sql =
  try
    let read_fd, write_fd = Unix.pipe () in
    let pid =
      Unix.create_process (sqlite3_program ())
        [| "sqlite3"; "-readonly"; "-json"; db_path; sql |]
        Unix.stdin write_fd Unix.stderr
    in
    Unix.close write_fd;
    let channel = Unix.in_channel_of_descr read_fd in
    let buffer = Buffer.create 4096 in
    (try
       while true do
         Buffer.add_channel buffer channel 4096
       done
     with End_of_file -> ());
    close_in_noerr channel;
    match Unix.waitpid [] pid with
    | _, Unix.WEXITED 0 -> (
        let text = Buffer.contents buffer in
        if String.trim text = "" then Some []
        else
          match Json.parse text with
          | Ok (Json.Array rows) -> Some rows
          | _ -> None)
    | _ -> None
  with _ -> None

let json_string_opt json key =
  match Json.find key json with
  | Some (Json.String value) -> Some (Some value)
  | Some Json.Null -> Some None
  | _ -> None

let json_int_opt json key =
  match Json.find key json with
  | Some Json.Null -> Some None
  | Some value -> Option.map (fun n -> Some n) (Json.as_int value)
  | None -> None

let zed_editor_row_of_json json =
  match
    ( Option.bind (Json.find "item_kind" json) Json.as_string,
      json_int_opt json "editor_id",
      Option.bind (Json.find "workspace_id" json) Json.as_int,
      json_string_opt json "workspace_paths",
      Option.bind (Json.find "timestamp" json) Json.as_string,
      json_string_opt json "buffer_path" )
  with
  | Some item_kind, Some editor_id, Some workspace_id, Some workspace_paths,
    Some timestamp, Some buffer_path ->
      Some
        {
          item_kind;
          editor_id;
          workspace_id;
          workspace_paths;
          timestamp;
          buffer_path;
        }
  | _ -> None

(* resolveZedSelection: active editor -> selections -> contents
   (db first, buffer file fallback) -> selection; every failure
   shape matches editor-zed.ts empty/unavailable. *)
let resolve_zed_selection ~db_path ~cwd =
  if db_path = "" then Zed_unavailable
  else
    let active_sql =
      "select i.kind as item_kind, e.item_id as editor_id, \
       i.workspace_id as workspace_id, w.paths as workspace_paths, \
       w.timestamp as timestamp, e.buffer_path as buffer_path \
       from items i \
       join panes p on p.pane_id = i.pane_id and p.workspace_id = i.workspace_id \
       join workspaces w on w.workspace_id = i.workspace_id \
       left join editors e on e.item_id = i.item_id and e.workspace_id = i.workspace_id \
       where i.active = 1 and p.active = 1 \
       order by w.timestamp desc"
    in
    match query_sqlite_json ~db_path active_sql with
    | None -> Zed_unavailable
    | Some raw -> (
        let rows = List.filter_map zed_editor_row_of_json raw in
        match zed_active_row ~raw_count:(List.length raw) ~rows ~cwd with
        | `Unavailable -> Zed_unavailable
        | `Empty -> Zed_empty
        | `Row row -> (
            match (row.buffer_path, row.editor_id) with
            | None, _ -> Zed_empty
            | _, None -> Zed_empty
            | Some buffer_path, Some editor_id -> (
                let selections_sql =
                  Printf.sprintf
                    "select start as selection_start, end as selection_end \
                     from editor_selections \
                     where editor_id = %d and workspace_id = %d"
                    editor_id row.workspace_id
                in
                match query_sqlite_json ~db_path selections_sql with
                | None -> Zed_unavailable
                | Some raw_selections ->
                    let decoded =
                      List.filter_map
                        (fun json ->
                          match
                            ( json_int_opt json "selection_start",
                              json_int_opt json "selection_end" )
                          with
                          | Some start, Some end_ -> Some (start, end_)
                          | _ -> None)
                        raw_selections
                    in
                    if raw_selections <> [] && decoded = [] then
                      Zed_unavailable
                    else
                      let byte_ranges =
                        List.filter_map
                          (function
                            | Some start, Some end_ -> Some (start, end_)
                            | _ -> None)
                          decoded
                      in
                      if byte_ranges = [] then Zed_unavailable
                      else
                        let contents_sql =
                          Printf.sprintf
                            "select contents from editors \
                             where item_id = %d and workspace_id = %d"
                            editor_id row.workspace_id
                        in
                        let contents =
                          match query_sqlite_json ~db_path contents_sql with
                          | Some (first :: _) -> (
                              match json_string_opt first "contents" with
                              | Some (Some text) -> Some text
                              | Some None -> read_file_opt buffer_path
                              | None -> read_file_opt buffer_path)
                          | _ -> read_file_opt buffer_path
                        in
                        match contents with
                        | None -> Zed_unavailable
                        | Some contents ->
                            Zed_selection
                              (zed_selection_of ~file_path:buffer_path
                                 ~contents ~byte_ranges))))

(* --- websocket session + poll loop (context/editor.ts connect /
   scheduleReconnect / scheduleZedPoll / reconnectWithDirectory,
   on a background thread; the TUI drains events on its tick) --- *)

type handle = {
  mutex : Mutex.t;
  mutable queue : event list;
  mutable stopped : bool;
  mutable directory : string;
  mutable preserve_selection : bool;
  mutable immediate_reconnect : bool;
  mutable clear_zed_key : bool;
  mutable socket : Unix.file_descr option;
}

let emit handle event =
  Mutex.lock handle.mutex;
  handle.queue <- handle.queue @ [ event ];
  Mutex.unlock handle.mutex

let drain handle =
  Mutex.lock handle.mutex;
  let events = handle.queue in
  handle.queue <- [];
  Mutex.unlock handle.mutex;
  events

let random_state =
  Random.State.make
    [|
      int_of_float (Unix.gettimeofday () *. 1000.) land 0x3fffffff;
      Unix.getpid ();
    |]

let random_bytes count =
  String.init count (fun _ -> Char.chr (Random.State.int random_state 256))

let handshake_request connection key =
  let auth =
    match connection.auth_token with
    | Some token -> "x-claude-code-ide-authorization: " ^ token ^ "\r\n"
    | None -> ""
  in
  Printf.sprintf
    "GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\n\
     Connection: Upgrade\r\nSec-WebSocket-Key: %s\r\n\
     Sec-WebSocket-Version: 13\r\n%s\r\n"
    connection.port key auth

let send_all fd text =
  let bytes = Bytes.of_string text in
  let rec go offset =
    if offset < Bytes.length bytes then
      let sent = Unix.send fd bytes offset (Bytes.length bytes - offset) [] in
      go (offset + sent)
  in
  go 0

let send_frame fd opcode payload =
  send_all fd
    (Websocket.encode_client_frame ~mask:(random_bytes 4) opcode payload)

(* Read the upgrade response; returns leftover bytes after the
   header terminator. Only a 101 with the matching accept key
   (when present) opens the session. *)
let read_handshake fd key =
  let buffer = Buffer.create 1024 in
  let chunk = Bytes.create 4096 in
  let rec go () =
    let text = Buffer.contents buffer in
    match
      let rec find index =
        if index + 4 > String.length text then None
        else if String.sub text index 4 = "\r\n\r\n" then Some index
        else find (index + 1)
      in
      find 0
    with
    | Some index ->
        let head = String.sub text 0 index in
        let leftover =
          String.sub text (index + 4) (String.length text - index - 4)
        in
        let status_ok =
          String.length head >= 12 && String.sub head 9 3 = "101"
        in
        let accept_ok =
          let expected = Websocket.accept_key key in
          let lower = String.lowercase_ascii head in
          match
            let needle = "sec-websocket-accept:" in
            let rec find index =
              if index + String.length needle > String.length lower then None
              else if String.sub lower index (String.length needle) = needle
              then Some (index + String.length needle)
              else find (index + 1)
            in
            find 0
          with
          | None -> true
          | Some start ->
              let rest =
                String.trim
                  (String.sub head start (String.length head - start))
              in
              let value =
                match String.index_opt rest '\r' with
                | Some stop -> String.sub rest 0 stop
                | None -> rest
              in
              String.trim value = expected
        in
        if status_ok && accept_ok then Some leftover else None
    | None ->
        if Buffer.length buffer > 65536 then None
        else
          match Platform.Process.select [ fd ] [] [] 5.0 with
          | [], _, _ -> None
          | _ ->
              let received = Unix.recv fd chunk 0 (Bytes.length chunk) [] in
              if received = 0 then None
              else begin
                Buffer.add_subbytes buffer chunk 0 received;
                go ()
              end
  in
  go ()

let run_session handle connection =
  let fd = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Mutex.lock handle.mutex;
  handle.socket <- Some fd;
  Mutex.unlock handle.mutex;
  Fun.protect
    ~finally:(fun () ->
      Mutex.lock handle.mutex;
      if handle.socket = Some fd then handle.socket <- None;
      Mutex.unlock handle.mutex;
      try Unix.close fd with _ -> ())
    (fun () ->
      Unix.connect fd
        (Unix.ADDR_INET (Unix.inet_addr_of_string "127.0.0.1", connection.port));
      let key = Websocket.base64_encode (random_bytes 16) in
      send_all fd (handshake_request connection key);
      match read_handshake fd key with
      | None -> `Failed
      | Some leftover ->
          emit handle (Status Connected);
          let client = make_client () in
          send_frame fd Websocket.Text (initialize_payload client);
          let parser = Websocket.make_parser () in
          let fragment = Buffer.create 1024 in
          let chunk = Bytes.create 16384 in
          let rec handle_frames = function
            | [] -> `Open
            | (frame : Websocket.frame) :: rest -> (
                match frame.opcode with
                | Websocket.Ping ->
                    send_frame fd Websocket.Pong frame.payload;
                    handle_frames rest
                | Websocket.Close -> `Closed
                | Websocket.Text | Websocket.Continuation ->
                    Buffer.add_string fragment frame.payload;
                    if frame.fin then begin
                      let text = Buffer.contents fragment in
                      Buffer.clear fragment;
                      let events, reply = handle_message client text in
                      List.iter (emit handle) events;
                      (match reply with
                       | Some payload -> send_frame fd Websocket.Text payload
                       | None -> ())
                    end;
                    handle_frames rest
                | _ -> handle_frames rest)
          in
          let rec loop pending =
            if handle.stopped then `Closed
            else
              match
                if pending = "" then
                  match Platform.Process.select [ fd ] [] [] 0.5 with
                  | [], _, _ -> `Timeout
                  | _ ->
                      let received =
                        Unix.recv fd chunk 0 (Bytes.length chunk) []
                      in
                      if received = 0 then `Closed
                      else `Data (Bytes.sub_string chunk 0 received)
                else `Data pending
              with
              | `Timeout -> loop ""
              | `Closed -> `Closed
              | `Data data -> (
                  match Websocket.feed_client parser data with
                  | Websocket.Protocol_error _ -> `Closed
                  | Websocket.Frames frames -> (
                      match handle_frames frames with
                      | `Open -> loop ""
                      | `Closed -> `Closed))
          in
          (match loop leftover with `Closed -> `Opened | `Open -> `Opened))

let sleep_interruptible handle seconds =
  let deadline = Unix.gettimeofday () +. seconds in
  let rec go () =
    if handle.stopped || handle.immediate_reconnect then ()
    else
      let remaining = deadline -. Unix.gettimeofday () in
      if remaining > 0. then begin
        Thread.delay (min remaining 0.05);
        go ()
      end
  in
  go ()

let poll_loop handle ~getenv ~home =
  let attempt = ref 0 in
  let last_zed_key : string option ref = ref None in
  let schedule_reconnect () =
    incr attempt;
    sleep_interruptible handle
      (float_of_int (reconnect_delay_ms !attempt) /. 1000.)
  in
  while not handle.stopped do
    if handle.clear_zed_key then begin
      handle.clear_zed_key <- false;
      last_zed_key := None
    end;
    if handle.immediate_reconnect then begin
      handle.immediate_reconnect <- false;
      attempt := 0
    end;
    let directory = handle.directory in
    let port = Editor_context.env_port getenv in
    match resolve_connection ~home ~directory ~port with
    | None ->
        if zed_terminal getenv then begin
          let db_path =
            resolve_zed_db_path ~getenv ~home ~is_file:is_regular_file
          in
          (match db_path with
           | None -> ()
           | Some db_path -> (
               match resolve_zed_selection ~db_path ~cwd:directory with
               | Zed_unavailable -> ()
               | Zed_empty | Zed_selection _ as result ->
                   let selection =
                     match result with
                     | Zed_selection selection -> Some selection
                     | _ -> None
                   in
                   let key = Editor_context.selection_key selection in
                   if !last_zed_key <> Some key then begin
                     last_zed_key := Some key;
                     emit handle (Selection_changed selection);
                     emit handle
                       (Status
                          (if selection = None then Disabled else Connected))
                   end));
          sleep_interruptible handle 1.0
        end
        else begin
          emit handle (Status Disabled);
          schedule_reconnect ()
        end
    | Some connection -> (
        emit handle (Status Connecting);
        match
          try run_session handle connection with _ -> `Failed
        with
        | `Opened | `Failed as outcome ->
            (* attempt resets when the socket opens *)
            if outcome = `Opened then attempt := 0;
            if not handle.stopped then begin
              emit handle (Status Connecting);
              if handle.immediate_reconnect then
                sleep_interruptible handle 0.
              else schedule_reconnect ()
            end)
  done

let start ~directory ~getenv ~home =
  let handle =
    {
      mutex = Mutex.create ();
      queue = [];
      stopped = false;
      directory;
      preserve_selection = false;
      immediate_reconnect = false;
      clear_zed_key = false;
      socket = None;
    }
  in
  let _thread =
    Thread.create (fun () -> try poll_loop handle ~getenv ~home with _ -> ()) ()
  in
  handle

let stop handle =
  handle.stopped <- true;
  Mutex.lock handle.mutex;
  let socket = handle.socket in
  Mutex.unlock handle.mutex;
  match socket with
  | Some fd -> (try Unix.shutdown fd Unix.SHUTDOWN_ALL with _ -> ())
  | None -> ()

(* context/editor.ts clearSelection also resets the Zed poll key *)
let clear_selection handle = handle.clear_zed_key <- true

(* preserveSelectionFromNewSession: the next reconnect keeps the
   current selection instead of clearing it *)
let preserve_selection_from_new_session handle =
  handle.preserve_selection <- true

(* reconnectWithDirectory: clear the selection (unless preserved),
   same directory stops there; a new directory drops the socket,
   resets backoff and reconnects at once *)
let reconnect handle ~directory =
  let same = handle.directory = directory in
  if handle.preserve_selection then handle.preserve_selection <- false
  else emit handle (Selection_changed None);
  if not same then begin
    handle.directory <- directory;
    handle.clear_zed_key <- true;
    handle.immediate_reconnect <- true;
    emit handle (Status Disabled);
    Mutex.lock handle.mutex;
    let socket = handle.socket in
    Mutex.unlock handle.mutex;
    match socket with
    | Some fd -> (try Unix.shutdown fd Unix.SHUTDOWN_ALL with _ -> ())
    | None -> ()
  end

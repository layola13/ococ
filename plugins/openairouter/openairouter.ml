(* openairouter: independent plugin package (not part of cxu, not
   core). A loopback OpenAI Responses router for occx (the OCaml
   Codex replica):

   - Inbound: occx Responses requests. The developer instructions
     and the occx tool set are stripped; the opencode system prompt
     (lib/system_prompt.ml, copied by build.sh) and the full
     opencode tool set (core + namespace + browser + execute +
     structured_output) are injected instead. The prompt shape the
     free-model gateway judges is therefore opencode's own.
   - Upstream: cxu relay groups through the cxu gateway
     (model relay:<provider>/<group>/<model>), opencode free models
     (model free:<model>, Bearer public + companion headers, via
     sqrequest when found so the TLS fingerprint matches), or an
     env-configured upstream (OPENAIROUTER_UPSTREAM_URL/KEY/MODEL,
     also the route for plain model names).
   - Tool calls are mapped 1:1 in both directions by the data-driven
     tables below: every named occx tool (A/B/C layers) and every
     opencode tool has an entry; nothing is dropped or exposed as a
     subset. Tools with no direct counterpart are synthesized onto
     exec_command (read-only shell synthesis or the router state
     machine script) with complete parameter/result shapes; the
     residual list lives in README.md.
   - call_id encodes the mapping source
     (or1.<b64url opencode name>.<b64url occx name>.<upstream id>)
     so reverse mapping of history is stateless. *)

(* ---------- small helpers ---------- *)

let getenv name =
  match Sys.getenv_opt name with Some v when v <> "" -> Some v | _ -> None

let starts_with s prefix =
  let n = String.length prefix in
  String.length s >= n && String.sub s 0 n = prefix

let ends_with s suffix =
  let n = String.length suffix and m = String.length s in
  m >= n && String.sub s (m - n) n = suffix

let contains s needle =
  let n = String.length needle and m = String.length s in
  let rec go i = i + n <= m && (String.sub s i n = needle || go (i + 1)) in
  n = 0 || go 0

let split_first s sep =
  match String.index_opt s sep with
  | None -> (s, None)
  | Some i ->
      ( String.sub s 0 i,
        Some (String.sub s (i + 1) (String.length s - i - 1)) )

let trim = String.trim

let log fmt =
  Printf.ksprintf (fun s -> Printf.eprintf "[openairouter] %s\n%!" s) fmt

(* ---------- JSON helpers (lib/json.ml) ---------- *)

let jstr s = Json.String s
let jint n = Json.Number (string_of_int n)
let jbool b = Json.Bool b
let jarr xs = Json.Array xs
let jobj xs = Json.Object xs
let get key json = Json.find key json
let get_str key json = Option.bind (get key json) Json.as_string
let get_str_d key json default = Option.value (get_str key json) ~default
let get_bool key json = Option.bind (get key json) Json.as_bool
let get_int key json = Option.bind (get key json) Json.as_int
let get_arr key json = Option.value (Option.bind (get key json) Json.as_array) ~default:[]
let get_obj key json = Option.value (Option.bind (get key json) Json.as_object) ~default:[]

let set_field key value = function
  | Json.Object fields ->
      Json.Object
        ((key, value) :: List.filter (fun (k, _) -> k <> key) fields)
  | _ -> Json.Object [ (key, value) ]

let drop_fields keys = function
  | Json.Object fields ->
      Json.Object (List.filter (fun (k, _) -> not (List.mem k keys)) fields)
  | other -> other

let parse_json text =
  match Json.parse text with Ok v -> Some v | Error _ -> None

let parse_args text =
  match parse_json text with
  | Some (Json.Object _ as v) -> v
  | Some v -> jobj [ ("value", v) ]
  | None -> jobj []

(* base64url, no padding *)
let b64_alphabet =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

let b64url_encode s =
  let buf = Buffer.create ((String.length s + 2) / 3 * 4) in
  let n = String.length s in
  let rec go i =
    if i < n then begin
      let a = Char.code s.[i] in
      let b = if i + 1 < n then Char.code s.[i + 1] else 0 in
      let c = if i + 2 < n then Char.code s.[i + 2] else 0 in
      Buffer.add_char buf b64_alphabet.[a lsr 2];
      Buffer.add_char buf b64_alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      if i + 1 < n then
        Buffer.add_char buf b64_alphabet.[((b land 15) lsl 2) lor (c lsr 6)];
      if i + 2 < n then Buffer.add_char buf b64_alphabet.[c land 63];
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents buf

let b64url_decode s =
  let value c =
    match String.index_opt b64_alphabet c with Some i -> i | None -> -1
  in
  let buf = Buffer.create (String.length s * 3 / 4 + 3) in
  let acc = ref 0 and bits = ref 0 and ok = ref true in
  String.iter
    (fun c ->
      if c <> '=' then begin
        let v = value c in
        if v < 0 then ok := false
        else begin
          acc := (!acc lsl 6) lor v;
          bits := !bits + 6;
          if !bits >= 8 then begin
            bits := !bits - 8;
            Buffer.add_char buf (Char.chr ((!acc lsr !bits) land 255))
          end
        end
      end)
    s;
  if !ok then Some (Buffer.contents buf) else None

(* standard base64 for payloads handed to the state script *)
let b64_encode s =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  in
  let buf = Buffer.create ((String.length s + 2) / 3 * 4) in
  let n = String.length s in
  let rec go i =
    if i < n then begin
      let a = Char.code s.[i] in
      let b = if i + 1 < n then Char.code s.[i + 1] else 0 in
      let c = if i + 2 < n then Char.code s.[i + 2] else 0 in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char buf
        (if i + 1 < n then alphabet.[((b land 15) lsl 2) lor (c lsr 6)]
         else '=');
      Buffer.add_char buf (if i + 2 < n then alphabet.[c land 63] else '=');
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents buf

let hash_hex s =
  let digest = Digest.string s in
  let buf = Buffer.create 32 in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    digest;
  Buffer.contents buf

let shell_quote s =
  "'" ^ String.concat "'\\''" (String.split_on_char '\'' s) ^ "'"

(* ---------- opencode tool catalog (upstream presentation) ----------
   Field names are extracted from lib/runner_provider.ml tool_schemas
   (core 20 precise), lib/tool_namespace.ml / the namespace entries of
   tool_schemas, and lib/browser_rpc.ml operations (tool_input_schema
   fields incl. aliases). Types are the schema types; nested shapes
   for question/todowrite/classify are spelled out in schema_of. *)

type ftype = S | I | N | B | A | O | Any

type tool_def = {
  name : string;
  desc : string;
  fields : (string * ftype * bool) list; (* name, type, required *)
}

let td name desc fields = { name; desc; fields }
let r name ty = (name, ty, true)
let o name ty = (name, ty, false)

let core_tools =
  [
    td "read" "Read a file or directory"
      [ r "path" S; o "offset" I; o "limit" I ];
    td "glob" "Find files matching a glob pattern"
      [ r "pattern" S; o "path" S; o "hidden" B; o "limit" I ];
    td "grep" "Search file contents"
      [
        r "pattern" S; o "path" S; o "include" S; o "literal" B;
        o "caseSensitive" B; o "limit" I;
      ];
    td "edit" "Replace exact text in a file"
      [ r "path" S; r "oldString" S; r "newString" S; o "replaceAll" B ];
    td "write" "Write a file" [ r "path" S; r "content" S ];
    td "patch" "Apply a patch text" [ r "patchText" S ];
    td "shell" "Execute a shell command"
      [ r "command" S; o "workdir" S; o "timeout" I; o "background" B;
        o "persistent" B ];
    td "question" "Ask the user questions" [ r "questions" A ];
    td "subagent" "Spawn a subagent in a child session"
      [ r "agent" S; r "description" S; r "prompt" S; o "model" S;
        o "sessionID" S ];
    td "todowrite" "Write the todo list" [ r "todos" A ];
    td "webfetch" "Fetch a URL"
      [ r "url" S; o "format" S; o "timeout" N ];
    td "websearch" "Search the web" [ r "query" S ];
    td "skill" "Load a skill" [ r "id" S ];
    td "wait" "Wait for background work" [];
    td "cancel" "Cancel background work" [ r "ids" A ];
    td "request_secret" "Request a secret from the user"
      [ r "name" S; o "reason" S; o "scope" S ];
    td "generate_image" "Generate or edit an image"
      [ r "prompt" S; o "images" A; o "aspect" S; o "resolution" S;
        o "model" S; o "path" S ];
    td "generate_video" "Generate a video"
      [ r "prompt" S; o "start" S; o "end" S; o "references" A;
        o "duration" I; o "aspect" S; o "resolution" S; o "sound" B;
        o "model" S; o "path" S ];
    td "cd" "Change the session working directory" [ r "path" S ];
    td "classify" "Classify input with a decision model"
      [ r "input" A; r "questions" A; o "model" S ];
  ]

let namespace_tools =
  [
    td "opencode_session_rename" "Rename a session"
      [ o "sessionID" S; r "title" S ];
    td "opencode_session_move" "Move a session to a directory"
      [ o "sessionID" S; r "directory" S ];
    td "opencode_session_create" "Create a session"
      [ o "title" S; o "directory" S; o "agent" S; o "model" S;
        o "prompt" S ];
    td "opencode_session_prompt" "Prompt a session"
      [ r "sessionID" S; r "text" S; o "queue" B ];
    td "opencode_session_search" "Search sessions"
      [ o "query" S; o "scope" S; o "directory" S; o "subagents" B;
        o "limit" I; o "offset" I ];
    td "opencode_session_read" "Read a session"
      [ r "sessionID" S; o "messageID" S; o "direction" S; o "limit" I;
        o "full" B ];
    td "opencode_session_interrupt" "Interrupt a session"
      [ r "sessionID" S ];
    td "opencode_worktree_create" "Create a worktree" [ r "name" S ];
    td "opencode_worktree_list" "List worktrees" [];
    td "opencode_worktree_remove" "Remove a worktree"
      [ r "directory" S; o "force" B ];
    td "opencode_models" "List models"
      [ o "query" S; o "provider" S; o "type" S; o "all" B; o "limit" I;
        o "offset" I ];
    td "opencode_artifact_create" "Create an artifact"
      [ r "title" S; o "files" A; o "directory" S; o "entry" S;
        o "provider" S; o "visibility" S ];
    td "opencode_artifact_read" "Read an artifact" [ r "id" S ];
    td "opencode_artifact_update" "Update an artifact"
      [ r "id" S; o "title" S; o "files" A; o "directory" S; o "entry" S ];
    td "opencode_artifact_delete" "Delete an artifact" [ r "id" S ];
    td "opencode_list_mcp_resources" "List MCP resources" [ o "server" S ];
    td "opencode_read_mcp_resource" "Read an MCP resource"
      [ r "server" S; r "uri" S ];
    td "opencode_list_mcp_events" "List MCP events" [ r "server" S ];
    td "machine_list" "List machines" [];
    td "machine_copy" "Copy between machines" [ r "from" O; r "to" O ];
    td "machine_move" "Move between machines" [ r "from" O; r "to" O ];
    td "machine_forward" "Forward a port" [ r "from" O; r "to" O ];
    td "machine_unforward" "Remove a port forward" [ r "id" S ];
    td "automation_create" "Create an automation"
      [ r "name" S; r "trigger" O; r "action" O; o "expires" S;
        o "timeout" I; o "state" S ];
    td "automation_update" "Update an automation"
      [ r "id" S; o "name" S; o "trigger" O; o "action" O; o "expires" S;
        o "timeout" I; o "state" S ];
    td "automation_list" "List automations" [];
    td "automation_pause" "Pause an automation" [ r "id" S ];
    td "automation_resume" "Resume an automation" [ r "id" S ];
    td "automation_delete" "Delete an automation" [ r "id" S ];
    td "console_watch_watch" "Watch console events"
      [ o "target" S; o "server" S; o "event" S; o "arguments" O;
        o "minutes" I; o "unattended" B ];
    td "console_watch_unwatch" "Stop watching" [ r "id" S ];
    td "console_watch_watches" "List watches" [];
    td "console_watch_events" "Read watched events" [];
  ]

(* browser_* : lib/browser_rpc.ml operations, dotted name flattened
   with the browser_ prefix and dots as underscores (direct-connect
   naming). Fields are the tool_input_schema fields. *)
let tab = [ r "tabID" S ]
let frame = [ o "frameID" S ]
let target = tab @ [ r "ref" S ]
let artifact = tab @ [ r "fileID" S ]
let snap_opts = [ o "maxChars" I; o "interactive" B; o "maxLines" I ]

let browser_tools =
  [
    td "browser_tabs_list" "List browser tabs" [];
    td "browser_tabs_open" "Open a browser tab"
      [ o "url" S; o "path" S; o "focus" B ];
    td "browser_tabs_focus" "Focus a browser tab" tab;
    td "browser_tabs_close" "Close a browser tab" tab;
    td "browser_navigate" "Navigate a tab" (tab @ [ o "url" S; o "path" S ]);
    td "browser_back" "Go back" tab;
    td "browser_forward" "Go forward" tab;
    td "browser_reload" "Reload a tab" (tab @ [ o "ignoreCache" B ]);
    td "browser_stop" "Stop loading" tab;
    td "browser_frames" "List frames" tab;
    td "browser_snapshot" "Snapshot a page"
      (tab @ frame @ [ o "ref" S; o "depth" I; o "boxes" B ] @ snap_opts);
    td "browser_find" "Find text in a page"
      (tab @ frame @ [ o "text" S; o "query" S ] @ snap_opts);
    td "browser_evaluate" "Evaluate JavaScript in a page"
      (tab @ frame @ [ o "ref" S; o "script" S; o "expression" S; o "code" S ]);
    td "browser_click" "Click an element"
      (target @ [ o "button" S; o "count" I; o "modifiers" A ]);
    td "browser_hover" "Hover an element" target;
    td "browser_drag" "Drag between elements"
      (tab @ [ r "from" S; r "to" S ]);
    td "browser_fill" "Fill an editable element"
      (target @ [ o "text" S; o "value" S ]);
    td "browser_fill_form" "Fill several fields" (tab @ [ r "fields" A ]);
    td "browser_select" "Select dropdown options"
      (target @ [ r "values" A ]);
    td "browser_check" "Set a checkbox" (target @ [ r "checked" B ]);
    td "browser_press" "Press a key" (tab @ [ r "key" S ]);
    td "browser_scroll" "Scroll a tab"
      (tab @ [ o "deltaX" I; r "deltaY" I ]);
    td "browser_wait" "Wait for a page condition"
      (tab @ frame
       @ [ o "condition" S; o "text" S; o "textGone" S; o "selector" S;
           o "ref" S; o "state" S; o "url" S; o "delayMs" I; o "time" N;
           o "ms" I; o "timeoutMs" I; o "timeout" I ]);
    td "browser_screenshot" "Screenshot a tab"
      (tab @ [ o "ref" S; o "fullPage" B; o "format" S; o "quality" I;
               o "maxWidth" I ]);
    td "browser_dialog" "Handle a page dialog"
      (tab @ [ r "action" S; o "promptText" S ]);
    td "browser_files_upload" "Upload files to a file input"
      (target @ [ r "paths" A ]);
    td "browser_files_drop" "Drop files on an element"
      (target @ [ r "paths" A ]);
    td "browser_files_list" "List tab files" tab;
    td "browser_files_get" "Copy a tab file to the server"
      (tab @ [ o "fileID" S; o "id" S ]);
    td "browser_console" "Read console messages"
      (tab @ [ o "level" S; o "limit" I ]);
    td "browser_network_list" "List captured requests"
      (tab @ [ o "urlContains" S; o "resourceType" S; o "limit" I ]);
    td "browser_network_get" "Inspect a captured request"
      (tab @ [ o "id" S; o "requestID" S; o "includeBody" B;
               o "includeResponseBody" B; o "maxBodyChars" I ]);
    td "browser_trace_start" "Start a performance trace"
      (tab @ [ o "durationMs" I ]);
    td "browser_trace_stop" "Stop a performance trace" tab;
    td "browser_trace_analyze" "Analyze a trace"
      (artifact @ [ o "limit" I ]);
    td "browser_cpu_start" "Start CPU sampling" tab;
    td "browser_cpu_stop" "Stop CPU sampling" tab;
    td "browser_cpu_analyze" "Analyze a CPU profile"
      (artifact @ [ o "limit" I ]);
    td "browser_heap_snapshot" "Capture a heap snapshot" tab;
    td "browser_heap_summary" "Summarize a heap snapshot"
      (artifact @ [ o "limit" I ]);
    td "browser_heap_query" "Query heap objects"
      (artifact @ [ o "name" S; o "limit" I ]);
    td "browser_heap_object" "Inspect a heap object"
      (artifact @ [ r "id" N; o "limit" I ]);
    td "browser_heap_compare" "Compare heap snapshots"
      (tab @ [ r "before" S; r "after" S; o "limit" I ]);
    td "browser_lighthouse" "Audit a tab with Lighthouse" tab;
  ]

let conditional_tools =
  [
    td "execute"
      "Run OCaml in a confined Code Mode runtime to script tool calls"
      [ r "code" S ];
    td "structured_output"
      "Return your final result to the script that started you" [];
  ]

let opencode_tools =
  core_tools @ namespace_tools @ browser_tools @ conditional_tools

let opencode_tool_names = List.map (fun t -> t.name) opencode_tools

let type_schema = function
  | S -> jobj [ ("type", jstr "string") ]
  | I -> jobj [ ("type", jstr "integer") ]
  | N -> jobj [ ("type", jstr "number") ]
  | B -> jobj [ ("type", jstr "boolean") ]
  | A -> jobj [ ("type", jstr "array"); ("items", jobj []) ]
  | O -> jobj [ ("type", jstr "object") ]
  | Any -> jobj []

let obj_schema fields =
  jobj
    [
      ("type", jstr "object");
      ( "properties",
        jobj (List.map (fun (n, ty, _) -> (n, type_schema ty)) fields) );
      ( "required",
        jarr
          (List.filter_map
             (fun (n, _, req) -> if req then Some (jstr n) else None)
             fields) );
      ("additionalProperties", jbool false);
    ]

let schema_of (tool : tool_def) =
  match tool.name with
  | "question" ->
      jobj
        [
          ("type", jstr "object");
          ( "properties",
            jobj
              [
                ( "questions",
                  jobj
                    [
                      ("type", jstr "array");
                      ("minItems", jint 1);
                      ( "items",
                        jobj
                          [
                            ("type", jstr "object");
                            ( "properties",
                              jobj
                                [
                                  ("question", type_schema S);
                                  ("header", type_schema S);
                                  ( "options",
                                    jobj
                                      [
                                        ("type", jstr "array");
                                        ( "items",
                                          jobj
                                            [
                                              ("type", jstr "object");
                                              ( "properties",
                                                jobj
                                                  [
                                                    ("label", type_schema S);
                                                    ( "description",
                                                      type_schema S );
                                                  ] );
                                              ( "required",
                                                jarr
                                                  [ jstr "label";
                                                    jstr "description" ] );
                                              ( "additionalProperties",
                                                jbool false );
                                            ] );
                                      ] );
                                  ("multiple", type_schema B);
                                ] );
                            ( "required",
                              jarr
                                [ jstr "question"; jstr "header";
                                  jstr "options" ] );
                            ("additionalProperties", jbool false);
                          ] );
                    ] );
              ] );
          ("required", jarr [ jstr "questions" ]);
          ("additionalProperties", jbool false);
        ]
  | "todowrite" ->
      jobj
        [
          ("type", jstr "object");
          ( "properties",
            jobj
              [
                ( "todos",
                  jobj
                    [
                      ("type", jstr "array");
                      ( "items",
                        jobj
                          [
                            ("type", jstr "object");
                            ( "properties",
                              jobj
                                [
                                  ("content", type_schema S);
                                  ( "status",
                                    jobj
                                      [
                                        ("type", jstr "string");
                                        ( "enum",
                                          jarr
                                            (List.map jstr
                                               [ "pending"; "in_progress";
                                                 "completed"; "cancelled" ]) );
                                      ] );
                                ] );
                            ("required", jarr [ jstr "content"; jstr "status" ]);
                            ("additionalProperties", jbool false);
                          ] );
                    ] );
              ] );
          ("required", jarr [ jstr "todos" ]);
          ("additionalProperties", jbool false);
        ]
  | "classify" ->
      (* input: [{type:"text",text}|{type:"value",value}];
         questions: [{type:"boolean"|"choice"|"score",name,
         instructions,...}] (lib/runner_provider.ml classify). *)
      jobj
        [
          ("type", jstr "object");
          ( "properties",
            jobj
              [
                ("input", jobj [ ("type", jstr "array"); ("items", jobj []) ]);
                ( "questions",
                  jobj [ ("type", jstr "array"); ("items", jobj []) ] );
                ("model", type_schema S);
              ] );
          ("required", jarr [ jstr "input"; jstr "questions" ]);
          ("additionalProperties", jbool false);
        ]
  | "structured_output" ->
      jobj [ ("type", jstr "object"); ("additionalProperties", jbool true) ]
  | "shell" ->
      jobj
        [
          ("type", jstr "object");
          ( "properties",
            jobj
              [
                ( "command",
                  jobj
                    [ ("type", jstr "string");
                      ("description", jstr "Shell command string to execute") ] );
                ( "workdir",
                  jobj
                    [ ("type", jstr "string");
                      ( "description",
                        jstr
                          "Working directory to execute the command in. \
                           Defaults to the current working directory." ) ] );
                ( "timeout",
                  jobj
                    [ ("type", jstr "integer"); ("minimum", jint 0);
                      ( "description",
                        jstr
                          "Optional timeout in milliseconds. The foreground \
                           wait defaults to 120000 and is capped at 600000." ) ] );
                ("background", type_schema B);
                ("persistent", type_schema B);
              ] );
          ("required", jarr [ jstr "command" ]);
          ("additionalProperties", jbool false);
        ]
  | _ -> obj_schema tool.fields

let upstream_tool_json (tool : tool_def) =
  jobj
    [
      ("type", jstr "function");
      ("name", jstr tool.name);
      ("description", jstr tool.desc);
      ("parameters", schema_of tool);
      ("strict", jbool false);
    ]

(* ---------- mapping tables (data-driven, complete) ---------- *)

(* opencode tool -> occx tool it is emitted as. kind:
   function   plain function call with transformed arguments
   custom     freeform custom_tool_call (apply_patch / exec)
   hosted     hosted tool call item (web_search / image_generation)
   exec       synthesized exec_command (shell synthesis)
   state      synthesized exec_command running the router state
              machine script (router-side semantics, occx executes)
   message    converted to an assistant message (structured_output)
   passthrough same name both sides (mcp__<server>.<tool>, dynamic)
   The occx column is the primary target when the client declared
   it; otherwise the exec/state synthesis fallback applies. *)
type oc_map = { oc : string; occx : string; kind : string; note : string }

let om oc occx kind note = { oc; occx; kind; note }

let oc_to_occx_table =
  [
    om "read" "exec_command" "exec"
      "read-only shell synthesis; media path -> view_image";
    om "glob" "exec_command" "exec" "python3 glob synthesis";
    om "grep" "exec_command" "exec" "rg/grep synthesis";
    om "edit" "apply_patch" "custom" "synthesized Update File patch";
    om "write" "apply_patch" "custom" "synthesized Add File patch";
    om "patch" "apply_patch" "custom" "patchText freeform identity";
    om "shell" "exec_command" "function"
      "command<->cmd, timeout<->yield_time_ms, extra fields preserved";
    om "question" "message_user.request_user_input" "function"
      "questions/options reshaped, ids synthesized";
    om "subagent" "multi_agent_v1.spawn_agent" "function"
      "prompt->message, agent->agent_type; wait tool synthesizes \
       wait_agent for synchronous join";
    om "todowrite" "update_plan" "function" "todos<->plan steps";
    om "webfetch" "exec_command" "exec" "curl synthesis";
    om "websearch" "web_search" "hosted"
      "hosted web_search, else web.run, else curl search synthesis";
    om "skill" "exec_command" "state" "skill file lookup synthesis";
    om "wait" "multi_agent_v1.wait_agent" "function"
      "targets from spawn history; no agents -> clock.sleep/exec";
    om "cancel" "multi_agent_v1.close_agent" "function"
      "one close_agent per id (call_id indexed, outputs merged)";
    om "request_secret" "message_user.request_user_input" "function"
      "secret prompt as a user question";
    om "generate_image" "image_generation" "hosted"
      "hosted image_generation, else imagegen, else state job";
    om "generate_video" "exec_command" "state"
      "no occx video tool: router job registry (residual)";
    om "cd" "exec_command" "exec"
      "cd validation; later shell/read workdir derived from history";
    om "classify" "exec_command" "state"
      "no occx decision model: shape-complete state echo (residual)";
    om "opencode_session_rename" "exec_command" "state" "session registry";
    om "opencode_session_move" "exec_command" "state" "session registry";
    om "opencode_session_create" "multi_agent_v1.spawn_agent" "function"
      "with prompt -> spawn_agent; without -> session registry";
    om "opencode_session_prompt" "multi_agent_v1.send_input" "function"
      "sessionID->target, text->message";
    om "opencode_session_search" "exec_command" "state" "session registry";
    om "opencode_session_read" "exec_command" "state" "session registry";
    om "opencode_session_interrupt" "collaboration.interrupt_agent"
      "function" "else multi_agent_v1.close_agent";
    om "opencode_worktree_create" "exec_command" "exec" "git worktree add";
    om "opencode_worktree_list" "exec_command" "exec" "git worktree list";
    om "opencode_worktree_remove" "exec_command" "exec"
      "git worktree remove";
    om "opencode_models" "exec_command" "state"
      "cxu store + free list, BM25/substring query filter";
    om "opencode_artifact_create" "exec_command" "state" "artifact store";
    om "opencode_artifact_read" "exec_command" "state" "artifact store";
    om "opencode_artifact_update" "exec_command" "state" "artifact store";
    om "opencode_artifact_delete" "exec_command" "state" "artifact store";
    om "opencode_list_mcp_resources" "list_mcp_resources" "function"
      "same semantics";
    om "opencode_read_mcp_resource" "read_mcp_resource" "function"
      "same semantics";
    om "opencode_list_mcp_events" "exec_command" "state"
      "router event log (residual: no occx event stream)";
    om "machine_list" "exec_command" "state" "machine registry";
    om "machine_copy" "exec_command" "exec" "cp synthesis (local)";
    om "machine_move" "exec_command" "exec" "mv synthesis (local)";
    om "machine_forward" "exec_command" "state" "ssh -L registry";
    om "machine_unforward" "exec_command" "state" "ssh -L registry";
    om "automation_create" "exec_command" "state"
      "automation registry (residual: no scheduler)";
    om "automation_update" "exec_command" "state" "automation registry";
    om "automation_list" "exec_command" "state" "automation registry";
    om "automation_pause" "exec_command" "state" "automation registry";
    om "automation_resume" "exec_command" "state" "automation registry";
    om "automation_delete" "exec_command" "state" "automation registry";
    om "console_watch_watch" "exec_command" "state" "watch registry";
    om "console_watch_unwatch" "exec_command" "state" "watch registry";
    om "console_watch_watches" "exec_command" "state" "watch registry";
    om "console_watch_events" "exec_command" "state" "watch event log";
  ]
  @ List.map
      (fun (tool : tool_def) ->
        om tool.name "exec_command" "state"
          "browser state machine + curl fetch synthesis (residual: no \
           real browser rendering/JS)")
      browser_tools
  @ [
      om "execute" "exec" "custom"
        "code-mode freeform when declared, else state echo (residual: \
         OCaml codemode cannot run on occx)";
      om "structured_output" "message_user.send_message_to_user_async"
        "message" "final JSON emitted as assistant message text";
    ]

(* occx tool -> opencode tool used when translating client history
   upstream. Covers A layer (14 default leaves), conditional tools,
   B layer (unwired) and C layer named tools; mcp__<server>.<tool>
   and unknown dynamic/extension namespaces pass through by name. *)
type occx_map = { occx : string; oc : string; kind : string; note : string }

let xm occx oc kind note = { occx; oc; kind; note }

let occx_to_oc_table =
  [
    (* A layer *)
    xm "exec_command" "shell" "function" "cmd->command, yield->timeout";
    xm "write_stdin" "shell" "function"
      "chars as command; empty chars -> wait";
    xm "apply_patch" "patch" "custom" "freeform -> patchText";
    xm "message_user.request_user_input" "question" "function" "reshaped";
    xm "view_image" "read" "function" "path read (media)";
    xm "multi_agent_v1.spawn_agent" "subagent" "function"
      "message->prompt, agent_type->agent";
    xm "multi_agent_v1.send_input" "opencode_session_prompt" "function"
      "target->sessionID, message->text";
    xm "multi_agent_v1.resume_agent" "subagent" "function"
      "sessionID=target, prompt=resume";
    xm "multi_agent_v1.wait_agent" "wait" "function" "targets in output";
    xm "multi_agent_v1.close_agent" "cancel" "function" "ids=[target]";
    xm "goals.get_goal" "todowrite" "function" "goal state in output";
    xm "goals.create_goal" "todowrite" "function"
      "objective as in_progress todo";
    xm "goals.update_goal" "todowrite" "function" "status mapped";
    xm "web_search" "websearch" "hosted" "hosted call -> websearch";
    (* conditional *)
    xm "update_plan" "todowrite" "function" "plan steps -> todos";
    xm "permissions.request_permissions" "question" "function"
      "permission request as question";
    xm "list_mcp_resources" "opencode_list_mcp_resources" "function" "";
    xm "list_mcp_resource_templates" "opencode_list_mcp_resources"
      "function" "templates flag preserved in output";
    xm "read_mcp_resource" "opencode_read_mcp_resource" "function" "";
    xm "mcp__<server>.<tool>" "mcp__<server>.<tool>" "passthrough"
      "same name/schema both sides";
    xm "tool_search" "execute" "function"
      "local BM25/substring over the opencode catalog; matched tools \
       injected into the translated output";
    xm "collaboration.spawn_agent" "subagent" "function" "";
    xm "collaboration.send_message" "opencode_session_prompt" "function" "";
    xm "collaboration.followup_task" "opencode_session_prompt" "function"
      "";
    xm "collaboration.wait_agent" "wait" "function" "";
    xm "collaboration.list_agents" "opencode_session_search" "function"
      "";
    xm "collaboration.interrupt_agent" "opencode_session_interrupt"
      "function" "";
    (* B layer (unwired in occx, still mapped) *)
    xm "shell_command" "shell" "function" "command identity";
    xm "exec" "execute" "custom" "code-mode freeform -> code";
    xm "get_context_remaining" "opencode_models" "function"
      "context budget preserved in output (residual)";
    xm "new_context" "opencode_session_create" "function" "";
    xm "clock.curr_time" "execute" "function" "time preserved in output";
    xm "clock.sleep" "wait" "function" "duration preserved in output";
    xm "environment_info" "execute" "function" "info preserved in output";
    xm "additional_context.get_additional_context" "execute" "function"
      "context preserved in output";
    xm "wait_for_environment" "wait" "function" "";
    xm "list_agent_models" "opencode_models" "function" "";
    xm "codex_settings.list" "execute" "function"
      "settings preserved in output";
    xm "codex_settings.update" "execute" "function"
      "settings preserved in output";
    xm "list_available_plugins_to_install" "execute" "function"
      "list preserved in output";
    xm "request_plugin_install" "execute" "function"
      "request preserved in output";
    xm "wait" "wait" "function" "cell wait (B layer bare wait)";
    xm "stop_agent" "cancel" "function" "ids=[target]";
    (* C layer *)
    xm "image_generation" "generate_image" "hosted" "";
    xm "imagegen" "generate_image" "function" "";
    xm "web.run" "websearch" "function" "query extracted";
    xm "message_user.request_user_input_async" "question" "function" "";
    xm "message_user.send_message_to_user_async" "execute" "function"
      "message preserved in output";
    xm "literature_search_query" "websearch" "function" "";
    xm "notes" "opencode_session_search" "function" "";
    xm "history" "opencode_session_search" "function" "";
    xm "read_item" "opencode_session_read" "function" "";
    xm "list_items" "opencode_session_search" "function" "";
    xm "search_contents" "opencode_session_search" "function" "";
    xm "background_agent" "subagent" "function" "realtime background agent";
    xm "remain_silent" "wait" "function" "realtime silence";
    xm "<dynamic>.<tool>" "<dynamic>.<tool>" "passthrough"
      "unknown dynamic/extension namespaces pass through by name";
  ]

let known_occx_namespaces =
  [
    "functions"; "multi_agent_v1"; "goals"; "message_user"; "permissions";
    "collaboration"; "clock"; "codex_settings"; "web"; "additional_context";
  ]

let is_passthrough_name name =
  if starts_with name "mcp__" then true
  else
    match split_first name '.' with
    | ns, Some _ ->
        (not (List.mem ns known_occx_namespaces))
        && not (List.mem name opencode_tool_names)
    | _ -> false

let oc_map_of name = List.find_opt (fun (m : oc_map) -> m.oc = name) oc_to_occx_table

let occx_map_of name =
  match List.find_opt (fun (m : occx_map) -> m.occx = name) occx_to_oc_table with
  | Some _ as found -> found
  | None ->
      if is_passthrough_name name then
        Some (xm name name "passthrough" "dynamic/mcp passthrough")
      else None

(* ---------- call_id encoding (stateless reverse mapping) ---------- *)

let encode_call_id oc occx upstream_id =
  "or1." ^ b64url_encode oc ^ "." ^ b64url_encode occx ^ "." ^ upstream_id

let decode_call_id call_id =
  if not (starts_with call_id "or1.") then None
  else
    let rest = String.sub call_id 4 (String.length call_id - 4) in
    match String.split_on_char '.' rest with
    | oc_b64 :: occx_b64 :: tail -> (
        match (b64url_decode oc_b64, b64url_decode occx_b64) with
        | Some oc, Some occx -> Some (oc, occx, String.concat "." tail)
        | _ -> None)
    | _ -> None

(* ---------- tool_search: local BM25/substring ---------- *)

let tokenize text =
  let buf = Buffer.create 16 in
  let tokens = ref [] in
  let flush () =
    if Buffer.length buf > 0 then begin
      tokens := Buffer.contents buf :: !tokens;
      Buffer.clear buf
    end
  in
  String.iter
    (fun c ->
      let c = Char.lowercase_ascii c in
      if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') then
        Buffer.add_char buf c
      else flush ())
    text;
  flush ();
  List.rev !tokens

let tool_search ~extra query limit =
  let docs =
    List.map
      (fun (tool : tool_def) ->
        ( tool.name,
          tool.desc ^ " " ^ tool.name ^ " "
          ^ String.concat " " (List.map (fun (n, _, _) -> n) tool.fields) ))
      opencode_tools
    @ extra
  in
  let query_tokens = tokenize query in
  let n_docs = float_of_int (List.length docs) in
  let doc_tokens = List.map (fun (name, text) -> (name, tokenize text)) docs in
  let avg_len =
    List.fold_left (fun acc (_, ts) -> acc + List.length ts) 0 doc_tokens
    |> float_of_int
    |> fun total -> if n_docs = 0. then 1. else total /. n_docs
  in
  let df token =
    List.fold_left
      (fun acc (_, ts) -> if List.mem token ts then acc + 1 else acc)
      0 doc_tokens
  in
  let k1 = 1.2 and b = 0.75 in
  let scored =
    List.map
      (fun (name, ts) ->
        let len = float_of_int (List.length ts) in
        let score =
          List.fold_left
            (fun acc token ->
              let tf =
                float_of_int
                  (List.length (List.filter (fun t -> t = token) ts))
              in
              if tf = 0. then acc
              else
                let df = float_of_int (df token) in
                let idf =
                  Float.log (1. +. ((n_docs -. df +. 0.5) /. (df +. 0.5)))
                in
                acc
                +. idf *. tf *. (k1 +. 1.)
                   /. (tf +. k1 *. (1. -. b +. (b *. len /. avg_len))))
            0. query_tokens
        in
        let substring_bonus =
          if query <> "" && contains (String.lowercase_ascii name)
               (String.lowercase_ascii query)
          then 2.0
          else 0.0
        in
        (name, score +. substring_bonus))
      doc_tokens
  in
  scored
  |> List.filter (fun (_, score) -> score > 0.)
  |> List.sort (fun (_, a) (_, b) -> compare b a)
  |> List.filteri (fun i _ -> i < limit)
  |> List.map fst

(* ---------- router state machine script ----------
   Synthesized onto exec_command for tools with no occx counterpart.
   occx executes it in the user's workspace; state lives under
   $OPENAIROUTER_STATE_DIR or ~/.openairouter/state.json. Payload is
   base64 JSON in the environment so no argument quoting can break. *)
let state_script =
  {py|import base64, hashlib, json, os, re, shutil, subprocess, sys, time, urllib.request
payload = json.loads(base64.b64decode(os.environ.get("OPENAIROUTER_PAYLOAD", "e30=")))
op = payload.get("op", ""); args = payload.get("args") or {}
state_dir = os.environ.get("OPENAIROUTER_STATE_DIR") or os.path.expanduser("~/.openairouter")
os.makedirs(state_dir, exist_ok=True)
state_path = os.path.join(state_dir, "state.json")
try:
    with open(state_path) as f: state = json.load(f)
except Exception:
    state = {}
for key in ["sessions","artifacts","automations","machines","forwards","watches","tabs","jobs","todos","events"]:
    state.setdefault(key, {} if key not in ("todos","events") else [])
def save():
    tmp = state_path + ".tmp"
    with open(tmp, "w") as f: json.dump(state, f)
    os.replace(tmp, state_path)
def nid(prefix, seed=""):
    return prefix + hashlib.md5((seed + str(time.time()) + str(len(json.dumps(state)))).encode()).hexdigest()[:16]
def out(obj):
    save(); print(json.dumps(obj, ensure_ascii=False))
def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "openairouter/1"})
    with urllib.request.urlopen(req, timeout=15) as resp:
        raw = resp.read(2000000)
    return raw.decode("utf-8", "replace")
def strip_html(html):
    html = re.sub(r"(?is)<(script|style).*?</\1>", " ", html)
    text = re.sub(r"(?s)<[^>]+>", "\n", html)
    text = re.sub(r"[ \t]+", " ", text)
    return "\n".join(l.strip() for l in text.splitlines() if l.strip())
def title_of(html, url):
    m = re.search(r"(?is)<title[^>]*>(.*?)</title>", html)
    return (m.group(1).strip()[:200] if m else url)
def tab_json(tab):
    return {"id": tab["id"], "url": tab.get("url","about:blank"), "title": tab.get("title",""),
            "loading": False, "canGoBack": bool(tab.get("history")), "canGoForward": False,
            "generation": tab.get("generation", 1)}
def get_tab():
    tid = args.get("tabID") or ""
    tab = state["tabs"].get(tid)
    if tab is None:
        tab = {"id": tid or nid("tab_"), "url": "about:blank", "title": "", "text": "", "history": [], "generation": 1, "elements": {}}
        state["tabs"][tab["id"]] = tab
    return tab
def load_into(tab, url):
    tab.setdefault("history", []).append(tab.get("url", "about:blank"))
    if url in ("", "about:blank"):
        tab.update(url="about:blank", title="", text="")
    elif url.startswith("http://") or url.startswith("https://"):
        html = fetch(url); tab.update(url=url, title=title_of(html, url), text=strip_html(html)[:100000], html=html[:200000])
    else:
        path = os.path.expanduser(url.replace("file://", ""))
        with open(path, errors="replace") as f: content = f.read(200000)
        tab.update(url=url, title=os.path.basename(path), text=strip_html(content) if path.endswith((".html",".htm")) else content[:100000])
    tab["generation"] = tab.get("generation", 1) + 1
try:
    if op == "skill":
        sid = args.get("id", ""); found = None
        roots = [os.path.expanduser("~/.config/opencode/skills"), os.path.expanduser("~/.opencode/skills"),
                 os.path.join(os.getcwd(), ".opencode/skills"), os.path.expanduser("~/.config/opencode/skill")]
        for root in roots:
            for cand in [os.path.join(root, sid, "SKILL.md"), os.path.join(root, sid + ".md")]:
                if os.path.isfile(cand): found = cand; break
            if found: break
        if found:
            with open(found, errors="replace") as f: print(f.read())
        else:
            print(json.dumps({"id": sid, "found": False, "searched": roots}))
    elif op == "models":
        relays = []
        store_path = os.environ.get("CXU_STORE") or os.path.expanduser("~/.config/opencode/cxu.json")
        try:
            with open(store_path) as f: store = json.load(f)
        except Exception:
            store = {}
        for prov in store.get("providers") or []:
            if prov.get("trashedAt"): continue
            for group in prov.get("groups") or []:
                for model in group.get("models") or []:
                    relays.append({"id": "relay:%s/%s/%s" % (prov.get("id",""), group.get("id",""), model),
                                   "provider": prov.get("id",""), "group": group.get("id",""), "model": model, "type": "chat"})
        for model in filter(None, os.environ.get("OPENAIROUTER_FREE_MODELS", "").split(",")):
            relays.append({"id": "free:" + model, "provider": "opencode", "group": "free", "model": model, "type": "chat"})
        query = (args.get("query") or "").lower(); provider = (args.get("provider") or "").lower()
        rows = [r for r in relays if (not query or query in r["id"].lower()) and (not provider or provider in r["provider"].lower())]
        offset = int(args.get("offset") or 0); limit = int(args.get("limit") or 20)
        out({"models": rows[offset:offset+limit], "total": len(rows)})
    elif op == "session_create":
        sid = nid("ses_", json.dumps(args, sort_keys=True))
        state["sessions"][sid] = {"id": sid, "title": args.get("title",""), "directory": args.get("directory",""),
            "agent": args.get("agent",""), "model": args.get("model",""), "status": "idle", "messages": []}
        out(state["sessions"][sid])
    elif op in ("session_rename","session_move","session_prompt","session_read","session_interrupt"):
        sid = args.get("sessionID") or "current"
        sess = state["sessions"].setdefault(sid, {"id": sid, "title": "", "directory": "", "status": "idle", "messages": []})
        if op == "session_rename": sess["title"] = args.get("title","")
        if op == "session_move": sess["directory"] = args.get("directory","")
        if op == "session_prompt":
            sess["messages"].append({"role": "user", "text": args.get("text","")}); sess["status"] = "queued" if args.get("queue") else "running"
        if op == "session_interrupt": sess["status"] = "interrupted"
        result = dict(sess)
        if op == "session_read":
            limit = int(args.get("limit") or 50); result["messages"] = sess["messages"][-limit:]
        out(result)
    elif op == "session_search":
        query = (args.get("query") or "").lower()
        rows = [s for s in state["sessions"].values() if not query or query in json.dumps(s).lower()]
        offset = int(args.get("offset") or 0); limit = int(args.get("limit") or 20)
        out({"sessions": rows[offset:offset+limit], "total": len(rows)})
    elif op.startswith("artifact_"):
        if op == "artifact_create":
            aid = nid("art_", json.dumps(args, sort_keys=True))
            adir = os.path.join(state_dir, "artifacts", aid); os.makedirs(adir, exist_ok=True)
            entry = args.get("entry") or "index.html"; base = os.path.expanduser(args.get("directory") or os.getcwd())
            files = args.get("files") or ([entry] if entry else [])
            copied = []
            for rel in files:
                src = rel if os.path.isabs(rel) else os.path.join(base, rel)
                if os.path.isfile(src):
                    dst = os.path.join(adir, os.path.basename(rel)); shutil.copyfile(src, dst); copied.append(os.path.basename(rel))
            state["artifacts"][aid] = {"id": aid, "title": args.get("title",""), "entry": entry, "files": copied,
                "provider": args.get("provider",""), "visibility": args.get("visibility","local"), "directory": adir}
            out(state["artifacts"][aid])
        elif op == "artifact_read":
            art = state["artifacts"].get(args.get("id",""))
            if not art: out({"id": args.get("id",""), "found": False})
            else:
                result = dict(art); entry_path = os.path.join(art["directory"], os.path.basename(art.get("entry") or "index.html"))
                if os.path.isfile(entry_path):
                    with open(entry_path, errors="replace") as f: result["content"] = f.read(100000)
                out(result)
        elif op == "artifact_update":
            art = state["artifacts"].setdefault(args.get("id",""), {"id": args.get("id",""), "directory": os.path.join(state_dir, "artifacts", args.get("id",""))})
            os.makedirs(art["directory"], exist_ok=True)
            for key in ("title","entry"):
                if args.get(key): art[key] = args[key]
            base = os.path.expanduser(args.get("directory") or os.getcwd()); copied = []
            for rel in args.get("files") or []:
                src = rel if os.path.isabs(rel) else os.path.join(base, rel)
                if os.path.isfile(src):
                    shutil.copyfile(src, os.path.join(art["directory"], os.path.basename(rel))); copied.append(os.path.basename(rel))
            if copied: art["files"] = copied
            out(art)
        elif op == "artifact_delete":
            art = state["artifacts"].pop(args.get("id",""), None)
            if art and art.get("directory","").startswith(os.path.join(state_dir, "artifacts")):
                shutil.rmtree(art["directory"], ignore_errors=True)
            out({"id": args.get("id",""), "deleted": bool(art)})
    elif op.startswith("automation_"):
        if op == "automation_create":
            aid = nid("aut_", json.dumps(args, sort_keys=True))
            state["automations"][aid] = dict(args, id=aid, state=args.get("state") or "active")
            out(state["automations"][aid])
        elif op == "automation_list":
            out({"automations": list(state["automations"].values())})
        else:
            aid = args.get("id",""); auto = state["automations"].setdefault(aid, {"id": aid})
            if op == "automation_update": auto.update({k: v for k, v in args.items() if k != "id"})
            if op == "automation_pause": auto["state"] = "paused"
            if op == "automation_resume": auto["state"] = "active"
            if op == "automation_delete": state["automations"].pop(aid, None); out({"id": aid, "deleted": True})
            else: out(auto)
    elif op == "machine_list":
        out({"machines": [{"id": "local", "name": os.uname().nodename if hasattr(os, "uname") else "local", "local": True}] + list(state["machines"].values())})
    elif op == "machine_forward":
        fid = nid("fwd_", json.dumps(args, sort_keys=True))
        frm = args.get("from") or {}; to = args.get("to") or {}
        record = {"id": fid, "from": frm, "to": to, "status": "registered"}
        host = to.get("machine") or frm.get("machine") or ""
        if host and host != "local" and frm.get("port") and to.get("port"):
            proc = subprocess.Popen(["ssh", "-N", "-L", "%s:localhost:%s" % (frm["port"], to["port"]), host],
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            record.update(status="running", pid=proc.pid)
        state["forwards"][fid] = record; out(record)
    elif op == "machine_unforward":
        record = state["forwards"].pop(args.get("id",""), None)
        if record and record.get("pid"):
            try: os.kill(record["pid"], 15)
            except Exception: pass
        out({"id": args.get("id",""), "removed": bool(record)})
    elif op.startswith("console_watch_"):
        if op == "console_watch_watch":
            wid = nid("watch_", json.dumps(args, sort_keys=True))
            state["watches"][wid] = dict(args, id=wid, status="watching"); out(state["watches"][wid])
        elif op == "console_watch_unwatch":
            out({"id": args.get("id",""), "removed": bool(state["watches"].pop(args.get("id",""), None))})
        elif op == "console_watch_watches":
            out({"watches": list(state["watches"].values())})
        elif op == "console_watch_events":
            events = list(state["events"])
            for watch in state["watches"].values():
                target = watch.get("target") or ""
                if target and os.path.isfile(os.path.expanduser(target)):
                    with open(os.path.expanduser(target), errors="replace") as f:
                        events.append({"watch": watch["id"], "target": target, "text": f.read()[-20000:]})
            out({"events": events[-100:]})
    elif op == "list_mcp_events":
        out({"server": args.get("server",""), "events": [e for e in state["events"] if e.get("server") == args.get("server")]})
    elif op == "classify":
        out({"input": args.get("input"), "questions": args.get("questions"), "answers": [],
             "unsupported": "no decision model is reachable through occx; classify shape preserved"})
    elif op == "generate_video":
        jid = nid("vid_", json.dumps(args, sort_keys=True))
        state["jobs"][jid] = dict(args, id=jid, kind="video", status="unsupported",
            unsupported="occx has no video generation tool; job recorded")
        out(state["jobs"][jid])
    elif op == "generate_image_fallback":
        jid = nid("img_", json.dumps(args, sort_keys=True))
        state["jobs"][jid] = dict(args, id=jid, kind="image", status="unsupported",
            unsupported="occx declared no image_generation/imagegen tool; job recorded")
        out(state["jobs"][jid])
    elif op == "execute_fallback":
        out({"code": args.get("code",""), "unsupported": "OCaml Code Mode cannot execute on occx; code preserved"})
    elif op == "todowrite_fallback":
        state["todos"] = args.get("todos") or []; out({"todos": state["todos"]})
    elif op.startswith("browser_"):
        name = op[len("browser_"):]
        if name == "tabs_list":
            tabs = [tab_json(t) for t in state["tabs"].values()]
            out({"tabs": tabs, "focusedTabID": tabs[-1]["id"] if tabs else None})
        elif name == "tabs_open":
            tab = {"id": nid("tab_"), "url": "about:blank", "title": "", "text": "", "history": [], "generation": 1, "elements": {}}
            state["tabs"][tab["id"]] = tab
            load_into(tab, args.get("url") or args.get("path") or "about:blank")
            out(tab_json(tab))
        elif name == "tabs_close":
            tab = get_tab(); state["tabs"].pop(tab["id"], None)
            tabs = [tab_json(t) for t in state["tabs"].values()]
            out({"tabs": tabs, "focusedTabID": tabs[-1]["id"] if tabs else None})
        elif name in ("tabs_focus","back","forward","reload","stop","frames"):
            tab = get_tab()
            if name == "back" and tab.get("history"): load_into(tab, tab["history"].pop())
            if name == "reload": load_into(tab, tab.get("url","about:blank"))
            if name == "frames": out({"tab": tab_json(tab), "frames": [{"id": "main", "url": tab.get("url",""), "name": ""}]})
            else: out(tab_json(tab))
        elif name == "navigate":
            tab = get_tab(); load_into(tab, args.get("url") or args.get("path") or "about:blank"); out(tab_json(tab))
        elif name in ("snapshot","find"):
            tab = get_tab(); text = tab.get("text","")
            if name == "find":
                needle = args.get("text") or args.get("query") or ""
                lines = [l for l in text.splitlines() if needle.lower() in l.lower()]
                text = "\n".join(lines)
            max_chars = int(args.get("maxChars") or 20000); max_lines = int(args.get("maxLines") or 500)
            lines = text.splitlines()[:max_lines]; text = "\n".join(lines)[:max_chars]
            out({"tab": tab_json(tab), "content": text, "truncated": len(text) >= max_chars})
        elif name == "evaluate":
            tab = get_tab()
            out({"tab": tab_json(tab), "value": None,
                 "unsupported": "no real browser JS engine through occx; script preserved", "script": args.get("script") or args.get("expression") or args.get("code") or ""})
        elif name in ("click","hover","drag","fill","fill_form","select","check","press","scroll","dialog"):
            tab = get_tab(); tab.setdefault("elements", {})
            if name == "fill": tab["elements"][args.get("ref","")] = args.get("text") or args.get("value") or ""
            if name == "fill_form":
                for field in args.get("fields") or []: tab["elements"][field.get("ref","")] = field.get("value", field.get("values", field.get("checked")))
            if name == "select": tab["elements"][args.get("ref","")] = args.get("values")
            if name == "check": tab["elements"][args.get("ref","")] = args.get("checked")
            if name == "dialog": out({"tab": tab_json(tab), "dialog": None})
            else: out(dict(tab_json(tab), elements=tab["elements"]))
        elif name == "wait":
            tab = get_tab(); delay = args.get("delayMs") or args.get("ms") or 0
            if delay: time.sleep(min(float(delay) / 1000.0, 30.0))
            needle = args.get("text") or ""
            met = (needle.lower() in tab.get("text","").lower()) if needle else True
            if args.get("textGone"): met = args["textGone"].lower() not in tab.get("text","").lower()
            out({"tab": tab_json(tab), "met": met, "waited": args.get("condition") or "load"})
        elif name == "screenshot":
            tab = get_tab()
            out({"tab": tab_json(tab), "path": "", "unsupported": "no browser rendering through occx; tab state preserved"})
        elif name in ("files_upload","files_drop"):
            tab = get_tab(); tab.setdefault("files", [])
            for path in args.get("paths") or []:
                tab["files"].append({"id": nid("file_"), "name": os.path.basename(path), "path": path,
                                      "bytes": os.path.getsize(path) if os.path.isfile(path) else 0, "state": "complete"})
            out(tab_json(tab))
        elif name == "files_list":
            tab = get_tab(); out({"tab": tab_json(tab), "files": tab.get("files", [])})
        elif name == "files_get":
            tab = get_tab(); fid = args.get("fileID") or args.get("id") or ""
            match = [f for f in tab.get("files", []) if f["id"] == fid]
            out({"tab": tab_json(tab), "files": match, "path": match[0]["path"] if match else ""})
        elif name == "console":
            tab = get_tab(); out({"tab": tab_json(tab), "messages": tab.get("console", []), "truncated": False, "dropped": 0})
        elif name == "network_list":
            tab = get_tab(); out({"tab": tab_json(tab), "requests": tab.get("requests", []), "truncated": False, "dropped": 0})
        elif name == "network_get":
            tab = get_tab(); rid = args.get("id") or args.get("requestID") or ""
            match = [r for r in tab.get("requests", []) if r.get("id") == rid]
            out({"tab": tab_json(tab), "request": match[0] if match else {"id": rid, "state": "unknown"},
                 "requestHeaders": [], "responseHeaders": [], "headersTruncated": False,
                 "requestBody": {"state": "notRequested"}, "responseBody": {"state": "notRequested"}})
        elif name in ("trace_start","cpu_start","heap_snapshot"):
            tab = get_tab(); fid = nid("file_", name)
            tab.setdefault("files", []).append({"id": fid, "name": name, "path": "", "bytes": 0, "state": "recording"})
            out(dict(tab_json(tab), fileID=fid, unsupported="no Chromium profiler through occx; recording registered"))
        elif name in ("trace_stop","cpu_stop"):
            tab = get_tab(); out({"tab": tab_json(tab), "files": tab.get("files", []), "durationMs": 0, "incomplete": True,
                                  "unsupported": "no Chromium profiler through occx"})
        elif name in ("trace_analyze","cpu_analyze","heap_summary","heap_query","heap_object","heap_compare","lighthouse"):
            tab = get_tab()
            base = {"tab": tab_json(tab), "unsupported": "no Chromium profiler/lighthouse through occx; shape preserved"}
            if name == "trace_analyze": base.update(metrics=[], events=[], insights=[])
            if name == "cpu_analyze": base.update(durationMs=0, functions=[])
            if name == "heap_summary": base.update(nodes=0, edges=0, selfBytes=0, classes=[])
            if name == "heap_query": base.update(nodes=[], truncated=False)
            if name == "heap_object": base.update(node=None, retainers=[])
            if name == "heap_compare": base.update(classes=[])
            if name == "lighthouse": base.update(files=[], scores=[])
            out(base)
        else:
            out({"unsupported": "unknown browser operation " + name, "args": args})
    else:
        out({"unsupported": "unknown router state op " + op, "args": args})
except Exception as exc:
    save()
    print(json.dumps({"error": str(exc), "op": op}))
    sys.exit(1)
|py}

let state_exec_command op args =
  let payload =
    b64_encode (Json.to_string (jobj [ ("op", jstr op); ("args", args) ]))
  in
  "OPENAIROUTER_PAYLOAD=" ^ payload ^ " python3 - <<'OPENAIROUTER_PY'\n"
  ^ state_script ^ "\nOPENAIROUTER_PY"

(* ---------- argument transforms ---------- *)

type ctx = {
  declared : string list; (* occx tools the client declared *)
  agent_ids : string list; (* spawn_agent ids seen in history *)
  cwd : string option; (* from environment_context / cd history *)
  dropped_reasoning : int;
      (* history reasoning items dropped for lack of encrypted_content;
         surfaced to the client as x-openairouter-dropped-reasoning *)
}

let empty_ctx =
  { declared = []; agent_ids = []; cwd = None; dropped_reasoning = 0 }
let declared ctx name = ctx.declared = [] || List.mem name ctx.declared

type emission = {
  occx : string;
  item_type : string; (* function_call | custom_tool_call |
                         web_search_call | image_generation_call | message *)
  payload : string; (* arguments JSON, freeform input, or message text *)
}

let fn occx args = { occx; item_type = "function_call"; payload = Json.to_string args }
let custom occx input = { occx; item_type = "custom_tool_call"; payload = input }
let exec_emission cmd = fn "exec_command" (jobj [ ("cmd", jstr cmd) ])
let state_emission op args = exec_emission (state_exec_command op args)

let media_extensions =
  [ ".png"; ".jpg"; ".jpeg"; ".gif"; ".webp"; ".bmp"; ".svg"; ".ico" ]

let is_media_path path =
  let lower = String.lowercase_ascii path in
  List.exists (ends_with lower) media_extensions

let lines_of text =
  let lines = String.split_on_char '\n' text in
  match List.rev lines with "" :: rest -> List.rev rest | _ -> lines

let edit_patch path old_string new_string =
  let buf = Buffer.create 256 in
  Buffer.add_string buf "*** Begin Patch\n*** Update File: ";
  Buffer.add_string buf path;
  Buffer.add_string buf "\n@@\n";
  List.iter
    (fun line -> Buffer.add_string buf ("-" ^ line ^ "\n"))
    (lines_of old_string);
  List.iter
    (fun line -> Buffer.add_string buf ("+" ^ line ^ "\n"))
    (lines_of new_string);
  Buffer.add_string buf "*** End Patch";
  Buffer.contents buf

let write_patch path content =
  let buf = Buffer.create 256 in
  Buffer.add_string buf "*** Begin Patch\n*** Add File: ";
  Buffer.add_string buf path;
  Buffer.add_char buf '\n';
  List.iter
    (fun line -> Buffer.add_string buf ("+" ^ line ^ "\n"))
    (lines_of content);
  Buffer.add_string buf "*** End Patch";
  Buffer.contents buf

(* Parse a synthesized single-file patch back to edit/write args when
   the shape matches exactly; otherwise None (caller keeps patch). *)
let parse_synthesized_patch text =
  let lines = lines_of text in
  let strip_prefix prefix line =
    if starts_with line prefix then
      Some (String.sub line (String.length prefix)
              (String.length line - String.length prefix))
    else None
  in
  match lines with
  | "*** Begin Patch" :: header :: rest -> (
      let body =
        match List.rev rest with
        | "*** End Patch" :: rev -> List.rev rev
        | _ -> rest
      in
      match strip_prefix "*** Add File: " header with
      | Some path ->
          let content =
            List.filter_map (strip_prefix "+") body |> String.concat "\n"
          in
          if List.for_all (fun l -> starts_with l "+") body then
            Some ("write", jobj [ ("path", jstr path); ("content", jstr content) ])
          else None
      | None -> (
          match strip_prefix "*** Update File: " header with
          | Some path ->
              let body =
                match body with "@@" :: tail -> tail | _ -> body
              in
              let olds = List.filter_map (strip_prefix "-") body in
              let news = List.filter_map (strip_prefix "+") body in
              if
                List.for_all
                  (fun l -> starts_with l "-" || starts_with l "+")
                  body
                && olds <> []
              then
                Some
                  ( "edit",
                    jobj
                      [
                        ("path", jstr path);
                        ("oldString", jstr (String.concat "\n" olds));
                        ("newString", jstr (String.concat "\n" news));
                      ] )
              else None
          | None -> None))
  | _ -> None

let question_to_occx args =
  let questions = get_arr "questions" args in
  jobj
    [
      ( "questions",
        jarr
          (List.mapi
             (fun i q ->
               jobj
                 [
                   ("id", jstr (Printf.sprintf "q%d" i));
                   ("header", jstr (get_str_d "header" q ""));
                   ("question", jstr (get_str_d "question" q ""));
                   ( "options",
                     jarr
                       (List.map
                          (fun opt ->
                            jobj
                              [
                                ("label", jstr (get_str_d "label" opt ""));
                                ( "description",
                                  jstr (get_str_d "description" opt "") );
                              ])
                          (get_arr "options" q)) );
                 ])
             questions) );
    ]

let question_from_occx args =
  jobj
    [
      ( "questions",
        jarr
          (List.map
             (fun q ->
               jobj
                 ([
                    ("question", jstr (get_str_d "question" q ""));
                    ("header", jstr (get_str_d "header" q ""));
                    ( "options",
                      jarr
                        (List.map
                           (fun opt ->
                             jobj
                               [
                                 ("label", jstr (get_str_d "label" opt ""));
                                 ( "description",
                                   jstr (get_str_d "description" opt "") );
                               ])
                           (get_arr "options" q)) );
                  ]
                 @
                 match get_bool "multiple" q with
                 | Some b -> [ ("multiple", jbool b) ]
                 | None -> []))
             (get_arr "questions" args)) );
    ]

let plan_status_of_todo = function
  | "cancelled" -> "completed"
  | other -> other

let todowrite_to_plan args =
  let todos = get_arr "todos" args in
  let cancelled =
    List.filter_map
      (fun todo ->
        if get_str_d "status" todo "" = "cancelled" then
          Some (get_str_d "content" todo "")
        else None)
      todos
  in
  jobj
    ([
       ( "plan",
         jarr
           (List.map
              (fun todo ->
                jobj
                  [
                    ("step", jstr (get_str_d "content" todo ""));
                    ( "status",
                      jstr (plan_status_of_todo (get_str_d "status" todo "pending")) );
                  ])
              todos) );
     ]
    @
    if cancelled = [] then []
    else
      [
        ( "explanation",
          jstr ("cancelled: " ^ String.concat "; " cancelled) );
      ])

let plan_to_todowrite args =
  jobj
    [
      ( "todos",
        jarr
          (List.map
             (fun step ->
               jobj
                 [
                   ("content", jstr (get_str_d "step" step ""));
                   ("status", jstr (get_str_d "status" step "pending"));
                 ])
             (get_arr "plan" args)) );
    ]

(* shell <-> exec_command: rename the core fields, preserve every
   other field verbatim in both directions (tty, sandbox_permissions,
   justification, prefix_rule, login, max_output_tokens, ...). *)
let shell_to_exec args =
  let fields = get_obj "" (jobj []) in
  ignore fields;
  let rename = function
    | "command" -> "cmd"
    | "timeout" -> "yield_time_ms"
    | other -> other
  in
  match args with
  | Json.Object fields ->
      Json.Object (List.map (fun (k, v) -> (rename k, v)) fields)
  | _ -> args

let exec_to_shell args =
  let rename = function
    | "cmd" -> "command"
    | "yield_time_ms" -> "timeout"
    | other -> other
  in
  match args with
  | Json.Object fields ->
      Json.Object (List.map (fun (k, v) -> (rename k, v)) fields)
  | _ -> args

let read_command ctx args =
  let path = get_str_d "path" args "" in
  let offset = Option.value (get_int "offset" args) ~default:1 in
  let limit = Option.value (get_int "limit" args) ~default:2000 in
  let start = max 1 offset in
  let stop = start + max 0 limit - 1 in
  let _ = ctx in
  Printf.sprintf
    "if [ -d %s ]; then ls -la -- %s; else awk 'NR>=%d && NR<=%d \
     {printf \"%%d: %%s\\n\", NR, $0}' %s; fi"
    (shell_quote path) (shell_quote path) start stop (shell_quote path)

let glob_command args =
  let pattern = get_str_d "pattern" args "" in
  let path = get_str_d "path" args "." in
  let hidden = get_bool "hidden" args = Some true in
  let limit = Option.value (get_int "limit" args) ~default:100 in
  Printf.sprintf
    "python3 -c %s %s %s %s %d"
    (shell_quote
       "import glob,os,sys; pat,base,hidden,limit=sys.argv[1],sys.argv[2],sys.argv[3]=='1',int(sys.argv[4]); \
        hits=sorted(glob.glob(os.path.join(base,pat),recursive=True)); \
        hits=[h for h in hits if hidden or '/.' not in h]; \
        print('\\n'.join(hits[:limit]))")
    (shell_quote pattern) (shell_quote path)
    (if hidden then "1" else "0") limit

let grep_command args =
  let pattern = get_str_d "pattern" args "" in
  let path = get_str_d "path" args "." in
  let include_ = get_str "include" args in
  let literal = get_bool "literal" args = Some true in
  let case_sensitive = get_bool "caseSensitive" args <> Some false in
  let limit = Option.value (get_int "limit" args) ~default:100 in
  let flags =
    (if literal then " -F" else "")
    ^ (if case_sensitive then "" else " -i")
    ^ (match include_ with
       | Some glob -> " -g " ^ shell_quote glob
       | None -> "")
  in
  Printf.sprintf
    "(rg -n%s -- %s %s 2>/dev/null || grep -rn%s -- %s %s 2>/dev/null) | \
     head -n %d; true"
    flags (shell_quote pattern) (shell_quote path)
    (if literal then " -F" else "")
    (shell_quote pattern) (shell_quote path) limit

let webfetch_command args =
  let url = get_str_d "url" args "" in
  let format = get_str_d "format" args "markdown" in
  let timeout =
    match get "timeout" args with
    | Some (Json.Number raw) -> raw
    | _ -> "30"
  in
  let curl =
    Printf.sprintf "curl -sL --max-time %s -- %s" timeout (shell_quote url)
  in
  if format = "html" then curl
  else
    curl ^ " | python3 -c "
    ^ shell_quote
        "import re,sys; html=sys.stdin.read(); \
         html=re.sub(r'(?is)<(script|style).*?</\\1>',' ',html); \
         text=re.sub(r'(?s)<[^>]+>','\\n',html); \
         print('\\n'.join(l.strip() for l in text.splitlines() if l.strip()))"

let machine_path value =
  match value with
  | Json.String s -> ("local", s)
  | Json.Object _ ->
      ( get_str_d "machine" value "local",
        get_str_d "path" value (get_str_d "directory" value "") )
  | _ -> ("local", "")

(* opencode call -> occx emission(s) *)
let oc_call_to_occx_raw (ctx : ctx) oc args : emission list =
  let with_workdir cmd =
    match ctx.cwd with
    | Some dir -> "cd -- " ^ shell_quote dir ^ " && " ^ cmd
    | None -> cmd
  in
  match oc with
  | "shell" -> [ fn "exec_command" (shell_to_exec args) ]
  | "read" ->
      let path = get_str_d "path" args "" in
      if is_media_path path && declared ctx "view_image" then
        [ fn "view_image" (jobj [ ("path", jstr path) ]) ]
      else [ exec_emission (with_workdir (read_command ctx args)) ]
  | "glob" -> [ exec_emission (with_workdir (glob_command args)) ]
  | "grep" -> [ exec_emission (with_workdir (grep_command args)) ]
  | "edit" ->
      [
        custom "apply_patch"
          (edit_patch (get_str_d "path" args "")
             (get_str_d "oldString" args "")
             (get_str_d "newString" args ""));
      ]
  | "write" ->
      [
        custom "apply_patch"
          (write_patch (get_str_d "path" args "")
             (get_str_d "content" args ""));
      ]
  | "patch" ->
      let text = get_str_d "patchText" args "" in
      let text =
        if starts_with (trim text) "*** Begin Patch" then text
        else "*** Begin Patch\n" ^ text ^ "\n*** End Patch"
      in
      [ custom "apply_patch" text ]
  | "question" ->
      if declared ctx "message_user.request_user_input" then
        [ fn "message_user.request_user_input" (question_to_occx args) ]
      else [ state_emission "execute_fallback" args ]
  | "subagent" ->
      let spawn_args =
        jobj
          ([
             ("message", jstr (get_str_d "prompt" args ""));
             ("agent_type", jstr (get_str_d "agent" args ""));
           ]
          @ (match get_str "model" args with
             | Some model -> [ ("model", jstr model) ]
             | None -> [])
          @ (match get_str "description" args with
             | Some desc -> [ ("description", jstr desc) ]
             | None -> [])
          @
          match get_str "sessionID" args with
          | Some session -> [ ("session_id", jstr session) ]
          | None -> [])
      in
      if declared ctx "multi_agent_v1.spawn_agent" then
        [ fn "multi_agent_v1.spawn_agent" spawn_args ]
      else if declared ctx "collaboration.spawn_agent" then
        [ fn "collaboration.spawn_agent" spawn_args ]
      else [ state_emission "session_create" args ]
  | "todowrite" ->
      if declared ctx "update_plan" then
        [ fn "update_plan" (todowrite_to_plan args) ]
      else [ state_emission "todowrite_fallback" args ]
  | "webfetch" -> [ exec_emission (webfetch_command args) ]
  | "websearch" ->
      let query = get_str_d "query" args "" in
      if declared ctx "web_search" then
        [
          {
            occx = "web_search";
            item_type = "web_search_call";
            payload =
              Json.to_string
                (jobj
                   [
                     ("type", jstr "search");
                     ("query", jstr query);
                     ("queries", jarr [ jstr query ]);
                   ]);
          };
        ]
      else if declared ctx "web.run" then
        [ fn "web.run" (jobj [ ("search_query", jarr [ jobj [ ("q", jstr query) ] ]) ]) ]
      else
        [
          exec_emission
            (Printf.sprintf
               "curl -sL --max-time 30 -- %s | python3 -c %s"
               (shell_quote
                  ("https://html.duckduckgo.com/html/?q=" ^ query))
               (shell_quote
                  "import re,sys,html; page=sys.stdin.read(); \
                   print('\\n'.join(html.unescape(re.sub(r'<[^>]+>','',m)) \
                   for m in re.findall(r'class=\"result__a\"[^>]*>(.*?)</a>',page)[:10]))"));
        ]
  | "skill" -> [ state_emission "skill" args ]
  | "wait" ->
      if ctx.agent_ids <> [] && declared ctx "multi_agent_v1.wait_agent"
      then
        [
          fn "multi_agent_v1.wait_agent"
            (jobj [ ("targets", jarr (List.map jstr ctx.agent_ids)) ]);
        ]
      else if declared ctx "clock.sleep" then
        [ fn "clock.sleep" (jobj [ ("duration_ms", jint 1000) ]) ]
      else [ exec_emission "sleep 1" ]
  | "cancel" ->
      let ids =
        List.filter_map Json.as_string (get_arr "ids" args)
      in
      let ids = if ids = [] then [ "" ] else ids in
      List.map
        (fun id ->
          if declared ctx "multi_agent_v1.close_agent" then
            fn "multi_agent_v1.close_agent" (jobj [ ("target", jstr id) ])
          else if declared ctx "collaboration.interrupt_agent" then
            fn "collaboration.interrupt_agent"
              (jobj [ ("target", jstr id) ])
          else if declared ctx "stop_agent" then
            fn "stop_agent" (jobj [ ("target", jstr id) ])
          else state_emission "session_interrupt" (jobj [ ("sessionID", jstr id) ]))
        ids
  | "request_secret" ->
      let name = get_str_d "name" args "secret" in
      let reason = get_str_d "reason" args "" in
      if declared ctx "message_user.request_user_input" then
        [
          fn "message_user.request_user_input"
            (jobj
               [
                 ( "questions",
                   jarr
                     [
                       jobj
                         [
                           ("id", jstr "secret");
                           ("header", jstr "Secret");
                           ( "question",
                             jstr
                               ("Provide the secret " ^ name
                               ^ if reason = "" then "" else " (" ^ reason ^ ")") );
                           ("options", jarr []);
                         ];
                     ] );
               ]);
        ]
      else [ state_emission "execute_fallback" args ]
  | "generate_image" ->
      if declared ctx "image_generation" then
        [
          {
            occx = "image_generation";
            item_type = "image_generation_call";
            payload = Json.to_string args;
          };
        ]
      else if declared ctx "imagegen" then [ fn "imagegen" args ]
      else [ state_emission "generate_image_fallback" args ]
  | "generate_video" -> [ state_emission "generate_video" args ]
  | "cd" ->
      let path = get_str_d "path" args "" in
      [ exec_emission ("cd -- " ^ shell_quote path ^ " && pwd") ]
  | "classify" -> [ state_emission "classify" args ]
  | "opencode_session_create" ->
      if get_str "prompt" args <> None && declared ctx "multi_agent_v1.spawn_agent"
      then
        [
          fn "multi_agent_v1.spawn_agent"
            (jobj
               ([
                  ("message", jstr (get_str_d "prompt" args ""));
                  ( "agent_type",
                    jstr (get_str_d "agent" args "general") );
                ]
               @
               match get_str "model" args with
               | Some model -> [ ("model", jstr model) ]
               | None -> []));
        ]
      else [ state_emission "session_create" args ]
  | "opencode_session_prompt" ->
      if declared ctx "multi_agent_v1.send_input" then
        [
          fn "multi_agent_v1.send_input"
            (jobj
               [
                 ("target", jstr (get_str_d "sessionID" args ""));
                 ("message", jstr (get_str_d "text" args ""));
               ]);
        ]
      else [ state_emission "session_prompt" args ]
  | "opencode_session_interrupt" ->
      if declared ctx "collaboration.interrupt_agent" then
        [
          fn "collaboration.interrupt_agent"
            (jobj [ ("target", jstr (get_str_d "sessionID" args "")) ]);
        ]
      else if declared ctx "multi_agent_v1.close_agent" then
        [
          fn "multi_agent_v1.close_agent"
            (jobj [ ("target", jstr (get_str_d "sessionID" args "")) ]);
        ]
      else [ state_emission "session_interrupt" args ]
  | "opencode_session_rename" -> [ state_emission "session_rename" args ]
  | "opencode_session_move" -> [ state_emission "session_move" args ]
  | "opencode_session_search" -> [ state_emission "session_search" args ]
  | "opencode_session_read" -> [ state_emission "session_read" args ]
  | "opencode_worktree_create" ->
      let name = get_str_d "name" args "" in
      [
        exec_emission
          (with_workdir
             (Printf.sprintf
                "git worktree add %s HEAD && git worktree list"
                (shell_quote name)));
      ]
  | "opencode_worktree_list" ->
      [ exec_emission (with_workdir "git worktree list") ]
  | "opencode_worktree_remove" ->
      let directory = get_str_d "directory" args "" in
      let force = if get_bool "force" args = Some true then " --force" else "" in
      [
        exec_emission
          (with_workdir
             (Printf.sprintf "git worktree remove%s %s" force
                (shell_quote directory)));
      ]
  | "opencode_models" -> [ state_emission "models" args ]
  | "opencode_artifact_create" -> [ state_emission "artifact_create" args ]
  | "opencode_artifact_read" -> [ state_emission "artifact_read" args ]
  | "opencode_artifact_update" -> [ state_emission "artifact_update" args ]
  | "opencode_artifact_delete" -> [ state_emission "artifact_delete" args ]
  | "opencode_list_mcp_resources" ->
      if declared ctx "list_mcp_resources" then
        [ fn "list_mcp_resources" args ]
      else [ state_emission "list_mcp_events" args ]
  | "opencode_read_mcp_resource" ->
      if declared ctx "read_mcp_resource" then
        [ fn "read_mcp_resource" args ]
      else [ state_emission "list_mcp_events" args ]
  | "opencode_list_mcp_events" -> [ state_emission "list_mcp_events" args ]
  | "machine_list" -> [ state_emission "machine_list" args ]
  | "machine_copy" | "machine_move" ->
      let from_machine, from_path =
        machine_path (Option.value (get "from" args) ~default:Json.Null)
      in
      let to_machine, to_path =
        machine_path (Option.value (get "to" args) ~default:Json.Null)
      in
      if from_machine = "local" && to_machine = "local" then
        [
          exec_emission
            (Printf.sprintf "%s -- %s %s"
               (if oc = "machine_copy" then "cp -r" else "mv")
               (shell_quote from_path) (shell_quote to_path));
        ]
      else
        [
          exec_emission
            (Printf.sprintf
               "echo %s; scp -r -- %s %s"
               (shell_quote
                  "openairouter: remote machine copy/move via scp")
               (shell_quote (from_machine ^ ":" ^ from_path))
               (shell_quote (to_machine ^ ":" ^ to_path)));
        ]
  | "machine_forward" -> [ state_emission "machine_forward" args ]
  | "machine_unforward" -> [ state_emission "machine_unforward" args ]
  | "automation_create" -> [ state_emission "automation_create" args ]
  | "automation_update" -> [ state_emission "automation_update" args ]
  | "automation_list" -> [ state_emission "automation_list" args ]
  | "automation_pause" -> [ state_emission "automation_pause" args ]
  | "automation_resume" -> [ state_emission "automation_resume" args ]
  | "automation_delete" -> [ state_emission "automation_delete" args ]
  | "console_watch_watch" -> [ state_emission "console_watch_watch" args ]
  | "console_watch_unwatch" ->
      [ state_emission "console_watch_unwatch" args ]
  | "console_watch_watches" ->
      [ state_emission "console_watch_watches" args ]
  | "console_watch_events" -> [ state_emission "console_watch_events" args ]
  | "execute" ->
      if declared ctx "exec" then
        [ custom "exec" (get_str_d "code" args "") ]
      else [ state_emission "execute_fallback" args ]
  | "structured_output" ->
      [
        {
          occx = "message_user.send_message_to_user_async";
          item_type = "message";
          payload = Json.to_string args;
        };
      ]
  | name when starts_with name "browser_" ->
      [ state_emission name args ]
  | name when is_passthrough_name name -> [ fn name args ]
  | name ->
      (* Unknown upstream tool: never drop it; preserve name+args in a
         state echo so the shape survives the round trip. *)
      [
        state_emission "execute_fallback"
          (jobj [ ("code", jstr (name ^ " " ^ Json.to_string args)) ]);
      ]

(* Exec syntheses carry the original opencode call in a trailing
   shell comment so history translation restores it exactly,
   statelessly. Shell itself needs none (field rename is reversible). *)
let oc_call_to_occx (ctx : ctx) oc args : emission list =
  let emissions = oc_call_to_occx_raw ctx oc args in
  if oc = "shell" then emissions
  else
    List.map
      (fun emission ->
        if emission.occx = "exec_command" && emission.item_type = "function_call"
        then
          let parsed = parse_args emission.payload in
          let cmd = get_str_d "cmd" parsed "" in
          let meta =
            b64url_encode
              (Json.to_string (jobj [ ("oc", jstr oc); ("args", args) ]))
          in
          {
            emission with
            payload =
              Json.to_string
                (set_field "cmd"
                   (jstr (cmd ^ "\n# openairouter:" ^ meta))
                   parsed);
          }
        else emission)
      emissions

let meta_of_exec_cmd cmd =
  let marker = "# openairouter:" in
  let rec find i =
    if i + String.length marker > String.length cmd then None
    else if String.sub cmd i (String.length marker) = marker then
      Some (i + String.length marker)
    else find (i + 1)
  in
  match find 0 with
  | None -> None
  | Some start -> (
      let encoded =
        String.sub cmd start (String.length cmd - start) |> trim
        |> String.split_on_char '\n' |> List.hd |> trim
      in
      match b64url_decode encoded with
      | Some text -> (
          match parse_json text with
          | Some json -> (
              match (get_str "oc" json, get "args" json) with
              | Some oc, Some args -> Some (oc, args)
              | _ -> None)
          | None -> None)
      | None -> None)

(* occx call -> opencode (name, args). [extra_search] feeds the local
   tool_search implementation. *)
let occx_call_to_oc ~extra_search occx args =
  match occx with
  | "exec_command" -> ("shell", exec_to_shell args)
  | "shell_command" -> ("shell", args)
  | "write_stdin" ->
      let chars = get_str_d "chars" args "" in
      if trim chars = "" then ("wait", jobj [])
      else
        ( "shell",
          jobj
            ([
               ("command", jstr chars);
               ("session_id", jstr (get_str_d "session_id" args ""));
             ]
            @
            match get_int "yield_time_ms" args with
            | Some ms -> [ ("timeout", jint ms) ]
            | None -> []) )
  | "apply_patch" -> (
      let text =
        match args with
        | Json.String s -> s
        | _ -> get_str_d "input" args (get_str_d "patchText" args "")
      in
      match parse_synthesized_patch text with
      | Some (name, parsed) -> (name, parsed)
      | None -> ("patch", jobj [ ("patchText", jstr text) ]))
  | "message_user.request_user_input"
  | "message_user.request_user_input_async" ->
      ("question", question_from_occx args)
  | "view_image" -> ("read", jobj [ ("path", jstr (get_str_d "path" args "")) ])
  | "multi_agent_v1.spawn_agent" | "collaboration.spawn_agent"
  | "background_agent" ->
      ( "subagent",
        jobj
          ([
             ("agent", jstr (get_str_d "agent_type" args "general"));
             ("description", jstr (get_str_d "description" args "subagent task"));
             ("prompt", jstr (get_str_d "message" args (get_str_d "prompt" args "")));
           ]
          @
          match get_str "model" args with
          | Some model -> [ ("model", jstr model) ]
          | None -> []) )
  | "multi_agent_v1.send_input" | "collaboration.send_message"
  | "collaboration.followup_task" ->
      ( "opencode_session_prompt",
        jobj
          [
            ("sessionID", jstr (get_str_d "target" args ""));
            ( "text",
              jstr (get_str_d "message" args (get_str_d "text" args "")) );
          ] )
  | "multi_agent_v1.resume_agent" ->
      ( "subagent",
        jobj
          [
            ("agent", jstr "general");
            ("description", jstr "resume subagent");
            ("prompt", jstr "Resume the previous task.");
            ("sessionID", jstr (get_str_d "target" args (get_str_d "id" args "")));
          ] )
  | "multi_agent_v1.wait_agent" | "collaboration.wait_agent"
  | "wait_for_environment" | "clock.sleep" | "remain_silent" | "wait" ->
      ("wait", jobj [])
  | "multi_agent_v1.close_agent" | "stop_agent" ->
      ( "cancel",
        jobj
          [ ("ids", jarr [ jstr (get_str_d "target" args (get_str_d "id" args "")) ]) ] )
  | "collaboration.interrupt_agent" ->
      ( "opencode_session_interrupt",
        jobj [ ("sessionID", jstr (get_str_d "target" args "")) ] )
  | "collaboration.list_agents" ->
      ("opencode_session_search", jobj [ ("query", jstr "") ])
  | "goals.get_goal" -> ("todowrite", jobj [ ("todos", jarr []) ])
  | "goals.create_goal" ->
      ( "todowrite",
        jobj
          [
            ( "todos",
              jarr
                [
                  jobj
                    [
                      ("content", jstr (get_str_d "objective" args ""));
                      ("status", jstr "in_progress");
                    ];
                ] );
          ] )
  | "goals.update_goal" ->
      ( "todowrite",
        jobj
          [
            ( "todos",
              jarr
                [
                  jobj
                    [
                      ("content", jstr (get_str_d "objective" args "goal"));
                      ( "status",
                        jstr
                          (match get_str_d "status" args "" with
                           | "complete" | "completed" -> "completed"
                           | "blocked" | "paused" -> "pending"
                           | _ -> "in_progress") );
                    ];
                ] );
          ] )
  | "web_search" ->
      let query =
        match get_str "query" args with
        | Some q -> q
        | None -> (
            match get_arr "queries" args with
            | Json.String q :: _ -> q
            | _ -> "")
      in
      ("websearch", jobj [ ("query", jstr query) ])
  | "web.run" ->
      let query =
        match get_arr "search_query" args with
        | first :: _ -> get_str_d "q" first ""
        | [] -> get_str_d "query" args ""
      in
      ("websearch", jobj [ ("query", jstr query) ])
  | "literature_search_query" ->
      ("websearch", jobj [ ("query", jstr (get_str_d "query" args "")) ])
  | "update_plan" -> ("todowrite", plan_to_todowrite args)
  | "permissions.request_permissions" ->
      ( "question",
        jobj
          [
            ( "questions",
              jarr
                [
                  jobj
                    [
                      ( "question",
                        jstr
                          ("Grant permissions: "
                          ^ Json.to_string
                              (Option.value (get "permissions" args)
                                 ~default:Json.Null)
                          ^ " "
                          ^ get_str_d "reason" args "") );
                      ("header", jstr "Permissions");
                      ( "options",
                        jarr
                          [
                            jobj
                              [ ("label", jstr "Grant");
                                ("description", jstr "Allow the request") ];
                            jobj
                              [ ("label", jstr "Deny");
                                ("description", jstr "Refuse the request") ];
                          ] );
                    ];
                ] );
          ] )
  | "list_mcp_resources" | "list_mcp_resource_templates" ->
      ("opencode_list_mcp_resources", args)
  | "read_mcp_resource" -> ("opencode_read_mcp_resource", args)
  | "tool_search" ->
      let query = get_str_d "query" args "" in
      let limit = Option.value (get_int "limit" args) ~default:8 in
      let matches = tool_search ~extra:extra_search query limit in
      ( "execute",
        jobj
          [
            ( "code",
              jstr
                ("(* tool_search " ^ query ^ " -> "
                ^ String.concat ", " matches ^ " *)") );
          ] )
  | "exec" ->
      let code =
        match args with
        | Json.String s -> s
        | _ -> get_str_d "code" args (get_str_d "input" args "")
      in
      ("execute", jobj [ ("code", jstr code) ])
  | "get_context_remaining" | "list_agent_models" ->
      ("opencode_models", jobj [])
  | "new_context" -> ("opencode_session_create", jobj [])
  | "image_generation" | "imagegen" -> ("generate_image", args)
  | "notes" | "history" | "list_items" | "search_contents" ->
      ( "opencode_session_search",
        jobj [ ("query", jstr (get_str_d "query" args "")) ] )
  | "read_item" ->
      ( "opencode_session_read",
        jobj [ ("sessionID", jstr (get_str_d "id" args "")) ] )
  | name when is_passthrough_name name -> (name, args)
  | name ->
      (* B/C layer and anything else named: lossless execute echo. *)
      ( "execute",
        jobj
          [
            ( "code",
              jstr ("(* " ^ name ^ " " ^ Json.to_string args ^ " *)") );
          ] )

(* occx tool output text -> opencode tool result text *)
let occx_output_to_oc ~oc ~occx output =
  let strip_exec_wrapper text =
    (* occx exec_command output shape:
       Chunk ID: ..\nWall time: ..\nProcess exited with code N\n
       Original token count: ..\nOutput:\n<body> *)
    let marker = "\nOutput:\n" in
    let rec find i =
      if i + String.length marker > String.length text then None
      else if String.sub text i (String.length marker) = marker then
        Some (i + String.length marker)
      else find (i + 1)
    in
    match find 0 with
    | Some start when starts_with text "Chunk ID:" ->
        String.sub text start (String.length text - start)
    | _ -> text
  in
  match (oc, occx) with
  | "question", _ -> (
      (* {"answers":{"q0":{"answers":["x"]}}} -> readable result *)
      match parse_json output with
      | Some json ->
          let answers = get_obj "answers" json in
          if answers = [] then output
          else
            answers
            |> List.map (fun (id, value) ->
                   let values =
                     List.filter_map Json.as_string (get_arr "answers" value)
                   in
                   id ^ ": " ^ String.concat ", " values)
            |> String.concat "\n"
      | None -> output)
  | "subagent", _ -> (
      match parse_json output with
      | Some json -> (
          match get_str "agent_id" json with
          | Some agent_id ->
              Json.to_string
                (jobj
                   [
                     ("session_id", jstr agent_id);
                     ("status", jstr "running");
                     ( "output",
                       jstr
                         "Subagent spawned; call wait to join, or \
                          opencode_session_prompt to send input." );
                   ])
          | None -> output)
      | None -> output)
  | "todowrite", "update_plan" -> "Plan updated."
  | "patch", _ | "edit", _ | "write", _ ->
      if trim output = "" then "Patch applied." else output
  | _, "exec_command" -> strip_exec_wrapper output
  | _ -> output

(* ---------- cxu store / relays / models discovery ---------- *)

let home_dir () = Option.value (getenv "HOME") ~default:"."

let config_dir () =
  match getenv "XDG_CONFIG_HOME" with
  | Some dir -> Filename.concat dir "opencode"
  | None -> Filename.concat (Filename.concat (home_dir ()) ".config") "opencode"

let cxu_store_path () =
  match
    List.find_map getenv
      [ "OPENAIROUTER_CXU_STORE"; "OPENAIROUTER_CXU_CONFIG"; "CXU_STORE" ]
  with
  | Some path -> path
  | None -> Filename.concat (config_dir ()) "cxu.json"

let read_file_opt path =
  try
    let ic = open_in_bin path in
    let buf = Buffer.create 4096 in
    (try
       while true do
         Buffer.add_channel buf ic 8192
       done
     with End_of_file -> ());
    close_in ic;
    Some (Buffer.contents buf)
  with Sys_error _ -> None

let load_cxu_store () =
  match read_file_opt (cxu_store_path ()) with
  | Some text -> Option.value (parse_json text) ~default:(jobj [])
  | None -> jobj []

let gateway_port () =
  let path =
    Filename.concat (Filename.dirname (cxu_store_path ())) "cxu-gateway.json"
  in
  match read_file_opt path with
  | Some text -> Option.bind (parse_json text) (get_int "port")
  | None -> None

let gateway_token store =
  match get "gateway" store with
  | Some gateway -> get_str "token" gateway
  | None -> None

type relay_group = {
  provider_id : string;
  provider_name : string;
  group_id : string;
  group_name : string;
  protocol : string;
  status : string;
  models : string list;
  context_window : int;
  max_output : int;
}

let relay_groups store =
  get_arr "providers" store
  |> List.filter (fun provider ->
         match get "trashedAt" provider with
         | None | Some Json.Null -> true
         | Some _ -> false)
  |> List.concat_map (fun provider ->
         let provider_id = get_str_d "id" provider "" in
         let provider_name = get_str_d "name" provider provider_id in
         get_arr "groups" provider
         |> List.map (fun group ->
                let models =
                  let listed =
                    List.filter_map Json.as_string (get_arr "models" group)
                  in
                  if listed <> [] then listed
                  else
                    List.filter_map Json.as_string
                      (get_arr "fetchedModels" group)
                in
                let context =
                  match get_int "contextWindow" group with
                  | Some value when value >= 1024 -> value
                  | _ -> 272_000
                in
                {
                  provider_id;
                  provider_name;
                  group_id = get_str_d "id" group "";
                  group_name =
                    get_str_d "name" group (get_str_d "id" group "");
                  protocol = get_str_d "responseProtocol" group "";
                  status = get_str_d "status" group "enabled";
                  models;
                  context_window = context;
                  max_output = 16_000;
                }))

let free_models () =
  match getenv "OPENAIROUTER_FREE_MODELS" with
  | Some list ->
      String.split_on_char ',' list |> List.map trim
      |> List.filter (fun s -> s <> "")
  | None -> []

(* Positive metadata on every model entry: a bare id/object entry
   reads as maxMessageTokens=0 in external CLIs and they refuse to
   serialize (the cxu catalog lesson). *)
let model_entry ~id ~owned_by ~context ~output =
  jobj
    [
      ("id", jstr id);
      ("object", jstr "model");
      ("created", jint 1686935000);
      ("owned_by", jstr owned_by);
      ("context_window", jint context);
      ("max_context_window", jint context);
      ("maxMessageTokens", jint context);
      ("max_input_tokens", jint context);
      ("contextWindow", jint context);
      ("context_length", jint context);
      ("max_context_tokens", jint context);
      ("maxTokens", jint context);
      ("maxOutputTokens", jint output);
      ("max_tokens", jint output);
      ("max_output_tokens", jint output);
      ( "capabilities",
        jobj
          [
            ("tools", jbool true);
            ("vision", jbool true);
            ( "reasoningEfforts",
              jarr [ jstr "low"; jstr "medium"; jstr "high" ] );
          ] );
      ( "reasoningEfforts",
        jarr [ jstr "low"; jstr "medium"; jstr "high" ] );
      ( "limit",
        jobj [ ("context", jint context); ("output", jint output) ] );
    ]

let models_json () =
  let store = load_cxu_store () in
  let relay_entries =
    relay_groups store
    |> List.concat_map (fun group ->
           List.map
             (fun model ->
               model_entry
                 ~id:
                   (Printf.sprintf "relay:%s/%s/%s" group.provider_id
                      group.group_id model)
                 ~owned_by:group.provider_id
                 ~context:group.context_window ~output:group.max_output)
             group.models)
  in
  let free_entries =
    List.map
      (fun model ->
        model_entry ~id:("free:" ^ model) ~owned_by:"opencode"
          ~context:272_000 ~output:16_000)
      (free_models ())
  in
  let env_entries =
    match (getenv "OPENAIROUTER_UPSTREAM_URL", getenv "OPENAIROUTER_UPSTREAM_MODEL") with
    | Some _, Some model ->
        [ model_entry ~id:model ~owned_by:"openairouter" ~context:272_000
            ~output:16_000 ]
    | _ -> []
  in
  jobj
    [
      ("object", jstr "list");
      ("data", jarr (relay_entries @ free_entries @ env_entries));
    ]

let relays_json () =
  let store = load_cxu_store () in
  let groups = relay_groups store in
  let providers =
    get_arr "providers" store
    |> List.filter (fun provider ->
           match get "trashedAt" provider with
           | None | Some Json.Null -> true
           | Some _ -> false)
    |> List.map (fun provider ->
           let provider_id = get_str_d "id" provider "" in
           jobj
             [
               ("id", jstr provider_id);
               ("name", jstr (get_str_d "name" provider provider_id));
               ("kind", jstr (get_str_d "kind" provider ""));
               ("baseUrl", jstr (get_str_d "baseUrl" provider ""));
               ( "groups",
                 jarr
                   (groups
                    |> List.filter (fun g -> g.provider_id = provider_id)
                    |> List.map (fun group ->
                           jobj
                             [
                               ("id", jstr group.group_id);
                               ("name", jstr group.group_name);
                               ("responseProtocol", jstr group.protocol);
                               ("status", jstr group.status);
                               ( "models",
                                 jarr (List.map jstr group.models) );
                               ( "model_ids",
                                 jarr
                                   (List.map
                                      (fun model ->
                                        jstr
                                          (Printf.sprintf "relay:%s/%s/%s"
                                             group.provider_id group.group_id
                                             model))
                                      group.models) );
                               ("context_window", jint group.context_window);
                               ("max_output_tokens", jint group.max_output);
                             ])) );
             ])
  in
  let spec_model ~id ~context ~output =
    jobj
      [
        ("id", jstr id);
        ("contextWindow", jint context);
        ("maxOutputTokens", jint output);
        ("maxMessageTokens", jint context);
      ]
  in
  let spec_relays =
    List.map
      (fun group ->
        jobj
          [
            ("provider", jstr group.provider_id);
            ("group", jstr group.group_id);
            ("protocol", jstr group.protocol);
            ( "models",
              jarr
                (List.map
                   (fun model ->
                     spec_model ~id:model ~context:group.context_window
                       ~output:group.max_output)
                   group.models) );
          ])
      groups
  in
  let spec_free =
    List.map
      (fun model -> spec_model ~id:model ~context:272_000 ~output:16_000)
      (free_models ())
  in
  jobj
    [
      ("object", jstr "relays");
      ("relays", jarr spec_relays);
      ("free", jarr spec_free);
      ("providers", jarr providers);
      ("free_models", jarr (List.map jstr (free_models ())));
      ( "free_model_ids",
        jarr (List.map (fun m -> jstr ("free:" ^ m)) (free_models ())) );
      ( "gateway",
        jobj
          [
            ( "port",
              match gateway_port () with
              | Some port -> jint port
              | None -> Json.Null );
            ("running", jbool (gateway_port () <> None));
          ] );
    ]

(* ---------- upstream routing ---------- *)

type upstream = {
  url : string;
  key : string option;
  model : string;
  kind : string; (* env | relay | free *)
  extra_headers : (string * string) list;
}

let url_encode_segment s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      if
        (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c = '-' || c = '_' || c = '.' || c = '~'
      then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c)))
    s;
  Buffer.contents buf

let normalize_upstream_url url =
  let url = trim url in
  let url =
    if ends_with url "/" then String.sub url 0 (String.length url - 1)
    else url
  in
  if ends_with url "/responses" then url
  else if ends_with url "/v1" then url ^ "/responses"
  else url ^ "/v1/responses"

let router_version = "0.1.0"

let opencode_version () =
  Option.value (getenv "OPENAIROUTER_OPENCODE_VERSION") ~default:"2.6.6"

(* Core session_headers order (lib/runner_provider.ml): session id,
   affinity pair, User-Agent, project, session, client. Header order
   is part of the shape the free gateway judges, so keep it exact. *)
let companion_headers ~session_id =
  let client = Option.value (getenv "OPENCODE_CLIENT") ~default:"cli" in
  [
    ("x-opencode-session-id", session_id);
    ("x-session-affinity", session_id);
    ("X-Session-Id", session_id);
    ( "User-Agent",
      Printf.sprintf "opencode/latest/%s/%s" (opencode_version ()) client );
    ("x-opencode-project", "global");
    ("x-opencode-session", session_id);
    ("x-opencode-client", client);
  ]

(* Free-model protocol per model, from the bundled catalog snapshot
   (lib/catalog_snapshot.ml, opencode provider): most free models are
   chat-completions (@ai-sdk/openai-compatible) at
   /inference/openai/v1, a few are Responses-native, a few are
   Anthropic messages, jev is systemone. Sending a Responses body to
   a chat-completions model is the wrong shape and the gateway
   answers 429 FreeUsageLimitError (probe 105556, 2026-12-29).
   Unknown ids default to chat-completions, the majority shape. *)
let free_responses_models =
  [
    "tinsel-alpha-free"; "crouton-alpha-free"; "subq-savant-1.4-free";
    "muse-spark-1.2-contributor-free"; "muse-ember-1.1-free";
    "muse-spark-1.3-contributor-free";
  ]

let free_messages_models =
  [
    "qwen4-max-free"; "minimax-m2.1-free"; "minimax-m2.5-free";
    "minimax-m3-free"; "qwen3.6-plus-free";
  ]

let free_protocol model =
  if List.mem model free_responses_models then "responses"
  else if List.mem model free_messages_models then "messages"
  else if model = "jev-1.13-free" then "systemone"
  else "chat"

(* Core session id shape (lib/message.ml Identifier): ses_ + 12 hex
   chars + 14 base62 chars. Derived deterministically from the seed
   so one conversation keeps one affinity id across turns. *)
let session_id_of_seed seed =
  let hash = hash_hex seed in
  let alphabet =
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
  in
  let random =
    String.init 14 (fun i ->
        let byte =
          int_of_string ("0x" ^ String.sub hash (12 + (i * 2) mod 20) 2)
        in
        alphabet.[byte mod 62])
  in
  "ses_" ^ String.sub hash 0 12 ^ random

let resolve_route ~session_id client_model =
  match getenv "OPENAIROUTER_UPSTREAM_URL" with
  | Some url ->
      let stripped =
        if starts_with client_model "relay:" then
          match String.split_on_char '/' client_model with
          | _ :: _ :: rest -> String.concat "/" rest
          | _ -> client_model
        else if starts_with client_model "free:" then
          String.sub client_model 5 (String.length client_model - 5)
        else client_model
      in
      Ok
        {
          url = normalize_upstream_url url;
          key = getenv "OPENAIROUTER_UPSTREAM_KEY";
          model =
            Option.value (getenv "OPENAIROUTER_UPSTREAM_MODEL")
              ~default:stripped;
          kind = "env";
          extra_headers = [];
        }
  | None ->
      if starts_with client_model "relay:" then begin
        let rest =
          String.sub client_model 6 (String.length client_model - 6)
        in
        match String.split_on_char '/' rest with
        | provider :: group :: model_parts when model_parts <> [] -> (
            let store = load_cxu_store () in
            match gateway_port () with
            | None ->
                Error
                  ( 502,
                    "cxu gateway is not running (no cxu-gateway.json port); \
                     start cxu relay sync first, then retry" )
            | Some port ->
                Ok
                  {
                    url =
                      Printf.sprintf
                        "http://127.0.0.1:%d/cxu/%s/%s/v1/responses" port
                        (url_encode_segment provider)
                        (url_encode_segment group);
                    key = gateway_token store;
                    model = String.concat "/" model_parts;
                    kind = "relay";
                    extra_headers = [];
                  })
        | _ ->
            Error
              ( 400,
                "relay model must look like relay:<provider>/<group>/<model>" )
      end
      else if starts_with client_model "free:" then
        let model =
          String.sub client_model 5 (String.length client_model - 5)
        in
        Ok
          {
            url =
              (if free_protocol model = "chat" then
                 "https://opencode.ai/inference/openai/v1/chat/completions"
               else "https://opencode.ai/inference/openai/v1/responses");
            key = Some "public";
            model;
            kind = "free";
            extra_headers = companion_headers ~session_id;
          }
      else
        Error
          ( 400,
            "plain model names need OPENAIROUTER_UPSTREAM_URL set; use \
             relay:<provider>/<group>/<model> or free:<model> (see \
             GET /v1/relays and GET /v1/models)" )

(* ---------- transport ---------- *)

let is_executable path =
  try Unix.access path [ Unix.X_OK ]; true with Unix.Unix_error _ -> false

let find_sqrequest () =
  let candidates_in dir =
    let plain = Filename.concat dir "sqrequest" in
    let exe = Filename.concat dir "sqrequest.exe" in
    let suffixed =
      try
        Sys.readdir dir |> Array.to_list
        |> List.filter (fun name -> starts_with name "sqrequest-")
        |> List.map (Filename.concat dir)
      with Sys_error _ -> []
    in
    (plain :: exe :: suffixed) |> List.filter is_executable
  in
  match
    List.find_map getenv [ "OPENAIROUTER_SQREQUEST"; "OPENCODE_SQREQUEST" ]
  with
  | Some path when is_executable path -> Some path
  | _ -> (
      let exe_dir = Filename.dirname Sys.executable_name in
      match candidates_in exe_dir with
      | found :: _ -> Some found
      | [] -> (
          match candidates_in (Sys.getcwd ()) with
          | found :: _ -> Some found
          | [] ->
              let path_dirs =
                String.split_on_char ':'
                  (Option.value (getenv "PATH") ~default:"")
              in
              List.find_map
                (fun dir ->
                  match candidates_in dir with
                  | found :: _ -> Some found
                  | [] -> None)
                path_dirs))

type http_result = {
  status : int;
  headers : (string * string) list;
  transport : string;
}

let header_value name headers =
  List.find_map
    (fun (k, v) ->
      if String.lowercase_ascii k = String.lowercase_ascii name then Some v
      else None)
    headers

(* Incremental reader over a file descriptor with a small pushback
   buffer, shared by socket and subprocess transports. *)
type reader = {
  fd : Unix.file_descr;
  mutable buf : string;
  mutable eof : bool;
}

let rec reader_fill reader =
  if reader.eof then false
  else
    let chunk = Bytes.create 16384 in
    match Unix.read reader.fd chunk 0 (Bytes.length chunk) with
    | 0 ->
        reader.eof <- true;
        false
    | n ->
        reader.buf <- reader.buf ^ Bytes.sub_string chunk 0 n;
        true
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> reader_fill reader

let reader_line reader =
  let rec go () =
    match String.index_opt reader.buf '\n' with
    | Some i ->
        let line = String.sub reader.buf 0 i in
        reader.buf <-
          String.sub reader.buf (i + 1) (String.length reader.buf - i - 1);
        Some (trim line)
    | None ->
        if reader_fill reader then go ()
        else if reader.buf <> "" then begin
          let line = reader.buf in
          reader.buf <- "";
          Some (trim line)
        end
        else None
  in
  go ()

let reader_exact reader count on_chunk =
  let remaining = ref count in
  while !remaining > 0 do
    if reader.buf = "" && not (reader_fill reader) then remaining := 0
    else begin
      let take = min !remaining (String.length reader.buf) in
      if take > 0 then begin
        on_chunk (String.sub reader.buf 0 take);
        reader.buf <-
          String.sub reader.buf take (String.length reader.buf - take);
        remaining := !remaining - take
      end
    end
  done

let reader_to_eof reader on_chunk =
  if reader.buf <> "" then begin
    on_chunk reader.buf;
    reader.buf <- ""
  end;
  let chunk = Bytes.create 16384 in
  let rec go () =
    match Unix.read reader.fd chunk 0 (Bytes.length chunk) with
    | 0 -> ()
    | n ->
        on_chunk (Bytes.sub_string chunk 0 n);
        go ()
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> go ()
  in
  go ()

let parse_status_line line =
  match String.split_on_char ' ' line with
  | _proto :: code :: _ -> int_of_string_opt code
  | _ -> None

let read_http_head reader =
  match reader_line reader with
  | None -> Error "empty upstream response"
  | Some status_line -> (
      match parse_status_line status_line with
      | None -> Error ("bad upstream status line: " ^ status_line)
      | Some status ->
          let rec headers acc =
            match reader_line reader with
            | None | Some "" -> List.rev acc
            | Some line -> (
                match split_first line ':' with
                | name, Some value -> headers ((trim name, trim value) :: acc)
                | _ -> headers acc)
          in
          Ok (status, headers []))

let stream_http_body reader headers on_chunk =
  let chunked =
    match header_value "transfer-encoding" headers with
    | Some value -> contains (String.lowercase_ascii value) "chunked"
    | None -> false
  in
  if chunked then begin
    let rec loop () =
      match reader_line reader with
      | None -> ()
      | Some size_line ->
          let size_text =
            match split_first size_line ';' with text, _ -> trim text
          in
          let size = int_of_string_opt ("0x" ^ size_text) in
          (match size with
           | Some 0 ->
               (* trailers until blank line *)
               let rec trailers () =
                 match reader_line reader with
                 | None | Some "" -> ()
                 | Some _ -> trailers ()
               in
               trailers ()
           | Some n ->
               reader_exact reader n on_chunk;
               ignore (reader_line reader);
               loop ()
           | None -> ())
    in
    loop ()
  end
  else
    match
      Option.bind (header_value "content-length" headers) int_of_string_opt
    with
    | Some length -> reader_exact reader length on_chunk
    | None -> reader_to_eof reader on_chunk

let parse_url url =
  let scheme, rest =
    match split_first url ':' with
    | scheme, Some rest when starts_with rest "//" ->
        (scheme, String.sub rest 2 (String.length rest - 2))
    | _ -> ("http", url)
  in
  let authority, path =
    match String.index_opt rest '/' with
    | Some i ->
        ( String.sub rest 0 i,
          String.sub rest i (String.length rest - i) )
    | None -> (rest, "/")
  in
  let host, port =
    match split_first authority ':' with
    | host, Some port_text ->
        (host, Option.value (int_of_string_opt port_text) ~default:80)
    | host, None -> (host, if scheme = "https" then 443 else 80)
  in
  (scheme, host, port, path)

let send_via_socket upstream body headers on_chunk =
  let _scheme, host, port, path = parse_url upstream.url in
  try
    let addr =
      (Unix.gethostbyname host).Unix.h_addr_list.(0)
    in
    let fd = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    Unix.setsockopt_float fd Unix.SO_RCVTIMEO 600.0;
    Unix.setsockopt_float fd Unix.SO_SNDTIMEO 60.0;
    Unix.connect fd (Unix.ADDR_INET (addr, port));
    let request =
      Printf.sprintf
        "POST %s HTTP/1.1\r\nHost: %s:%d\r\nContent-Type: \
         application/json\r\nAccept: application/json, \
         text/event-stream\r\nContent-Length: %d\r\nConnection: \
         close\r\n%s\r\n"
        path host port (String.length body)
        (headers
         |> List.map (fun (k, v) -> k ^ ": " ^ v ^ "\r\n")
         |> String.concat "")
    in
    let write_all text =
      let rec go pos =
        if pos < String.length text then
          go (pos + Unix.write_substring fd text pos (String.length text - pos))
      in
      go 0
    in
    write_all request;
    write_all body;
    let reader = { fd; buf = ""; eof = false } in
    let result =
      match read_http_head reader with
      | Error message -> Error message
      | Ok (status, resp_headers) ->
          stream_http_body reader resp_headers on_chunk;
          Ok { status; headers = resp_headers; transport = "socket" }
    in
    (try Unix.close fd with Unix.Unix_error _ -> ());
    result
  with
  | Unix.Unix_error (error, _, _) ->
      Error ("upstream connect failed: " ^ Unix.error_message error)
  | Not_found -> Error ("upstream host not found: " ^ host)

let write_temp_file prefix content =
  let path = Filename.temp_file prefix ".tmp" in
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc;
  (try Unix.chmod path 0o600 with Unix.Unix_error _ -> ());
  path

let send_via_subprocess ~transport argv stdin_text on_chunk =
  (* Single-threaded select pump: writing a large request body while
     reading the response must not depend on systhread scheduling
     around blocking pipe IO. *)
  try
    let in_read, in_write = Unix.pipe () in
    let out_read, out_write = Unix.pipe () in
    (* Without CLOEXEC the child inherits the write end of its own
       stdin pipe and EOF never arrives. *)
    List.iter Unix.set_close_on_exec [ in_read; in_write; out_read; out_write ];
    let pid =
      Unix.create_process_env argv.(0) argv (Unix.environment ()) in_read
        out_write Unix.stderr
    in
    Unix.close in_read;
    Unix.close out_write;
    Unix.set_nonblock in_write;
    Unix.set_nonblock out_read;
    let input_pos = ref 0 in
    let input_open = ref true in
    let output_open = ref true in
    let head_buffer = Buffer.create 4096 in
    let head = ref None in
    let find_head_end text =
      let rec search i =
        if i + 4 <= String.length text
           && String.sub text i 4 = "\r\n\r\n"
        then Some (i, i + 4)
        else if i + 2 <= String.length text
                && String.sub text i 2 = "\n\n"
        then Some (i, i + 2)
        else if i < String.length text then search (i + 1)
        else None
      in
      search 0
    in
    let feed_output chunk =
      match !head with
      | Some _ -> on_chunk chunk
      | None ->
          Buffer.add_string head_buffer chunk;
          let text = Buffer.contents head_buffer in
          (match find_head_end text with
           | None -> ()
           | Some (head_len, body_start) ->
               let head_text = String.sub text 0 head_len in
               let lines =
                 String.split_on_char '\n' head_text |> List.map trim
               in
               (match lines with
                | status_line :: header_lines -> (
                    match parse_status_line status_line with
                    | Some status ->
                        let headers =
                          List.filter_map
                            (fun line ->
                              match split_first line ':' with
                              | name, Some value ->
                                  Some (trim name, trim value)
                              | _ -> None)
                            header_lines
                        in
                        head := Some (status, headers)
                    | None -> head := Some (-1, []))
                | [] -> head := Some (-1, []));
               let rest =
                 String.sub text body_start
                   (String.length text - body_start)
               in
               if rest <> "" then on_chunk rest)
    in
    while !output_open do
      let readers = [ out_read ] in
      let writers =
        if !input_open && !input_pos < String.length stdin_text then
          [ in_write ]
        else []
      in
      if writers = [] && !input_open then begin
        (try Unix.close in_write with Unix.Unix_error _ -> ());
        input_open := false
      end;
      let readable, writable, _ =
        try Unix.select readers writers [] 10.0
        with Unix.Unix_error (Unix.EINTR, _, _) -> ([], [], [])
      in
      List.iter
        (fun _ ->
          let chunk = Bytes.create 16384 in
          match Unix.read out_read chunk 0 (Bytes.length chunk) with
          | 0 -> output_open := false
          | n -> feed_output (Bytes.sub_string chunk 0 n)
          | exception Unix.Unix_error (Unix.EAGAIN, _, _) -> ()
          | exception Unix.Unix_error (Unix.EINTR, _, _) -> ())
        readable;
      List.iter
        (fun _ ->
          match
            Unix.write_substring in_write stdin_text !input_pos
              (min 16384 (String.length stdin_text - !input_pos))
          with
          | n -> input_pos := !input_pos + n
          | exception Unix.Unix_error (Unix.EAGAIN, _, _) -> ()
          | exception Unix.Unix_error (Unix.EPIPE, _, _) ->
              input_pos := String.length stdin_text
          | exception Unix.Unix_error (Unix.EINTR, _, _) -> ())
        writable
    done;
    if !input_open then (try Unix.close in_write with Unix.Unix_error _ -> ());
    (try Unix.close out_read with Unix.Unix_error _ -> ());
    let _, status = Unix.waitpid [] pid in
    match (!head, status) with
    | Some (code, headers), _ when code > 0 ->
        Ok { status = code; headers; transport }
    | _, Unix.WEXITED code ->
        Error
          (Printf.sprintf "%s failed with exit code %d" transport code)
    | _ -> Error (transport ^ " produced no HTTP response")
  with Unix.Unix_error (error, _, _) ->
    Error (transport ^ " spawn failed: " ^ Unix.error_message error)

(* Core transport header order (lib/provider_transport.ml
   request_headers): session/companion headers, authorization
   appended, b3 + traceparent, content-type, content-length. *)
let trace_headers () =
  let seed =
    Printf.sprintf "%f:%d:%s" (Unix.gettimeofday ()) (Unix.getpid ())
      (hash_hex (string_of_float (Unix.gettimeofday ())))
  in
  let hex n = String.sub (hash_hex (seed ^ string_of_int n)) 0 n in
  let trace_id = hex 32 and span_id = hex 16 and parent_id = hex 16 in
  [
    ("b3", Printf.sprintf "%s-%s-1-%s" trace_id span_id parent_id);
    ("traceparent", Printf.sprintf "00-%s-%s-01" trace_id span_id);
  ]

let send_upstream upstream body on_chunk =
  let headers =
    if upstream.kind = "free" then
      upstream.extra_headers
      @ (match upstream.key with
         | Some key -> [ ("authorization", "Bearer " ^ key) ]
         | None -> [])
      @ trace_headers ()
      @ [
          ("content-type", "application/json");
          ("content-length", string_of_int (String.length body));
        ]
    else
      (match upstream.key with
       | Some key -> [ ("Authorization", "Bearer " ^ key) ]
       | None -> [])
      @ upstream.extra_headers
  in
  let scheme, _, _, _ = parse_url upstream.url in
  if scheme = "http" then send_via_socket upstream body headers on_chunk
  else
    match find_sqrequest () with
    | Some sqrequest ->
        let meta =
          jobj
            [
              ("url", jstr upstream.url);
              ("method", jstr "POST");
              ( "headers",
                jobj
                  ((if
                      List.exists
                        (fun (k, _) ->
                          String.lowercase_ascii k = "content-type")
                        headers
                    then []
                    else [ ("Content-Type", jstr "application/json") ])
                  @ List.map (fun (k, v) -> (k, jstr v)) headers) );
            ]
        in
        send_via_subprocess ~transport:"sqrequest"
          [| sqrequest; "--curl-compat" |]
          (Json.to_string meta ^ "\n" ^ body)
          on_chunk
    | None ->
        log
          "sqrequest not found; falling back to curl (free-model TLS \
           fingerprint missing)";
        let config =
          headers
          |> List.map (fun (k, v) ->
                 Printf.sprintf "header = \"%s: %s\"\n" k
                   (String.concat "\\\""
                      (String.split_on_char '"' v)))
          |> String.concat ""
        in
        let config_path = write_temp_file "openairouter-curl" config in
        let body_path = write_temp_file "openairouter-body" body in
        let result =
          send_via_subprocess ~transport:"curl"
            (Array.of_list
               ([ "curl"; "-sS"; "-N"; "-i"; "--max-time"; "600"; "-K";
                  config_path ]
               @ (if
                    List.exists
                      (fun (k, _) ->
                        String.lowercase_ascii k = "content-type")
                      headers
                  then []
                  else [ "-H"; "Content-Type: application/json" ])
               @ [ "--data-binary"; "@" ^ body_path; upstream.url ]))
            "" on_chunk
        in
        (try Sys.remove config_path with Sys_error _ -> ());
        (try Sys.remove body_path with Sys_error _ -> ());
        result

(* ---------- inbound request translation ---------- *)

(* Flatten occx declared tools: function / namespace / custom /
   hosted. Returns (declared occx names, passthrough tool JSONs to
   present upstream: mcp__* and dynamic namespaces). *)
let parse_declared_tools request =
  let declared = ref [] in
  let passthrough = ref [] in
  let add_function ~name tool =
    declared := name :: !declared;
    if is_passthrough_name name then
      passthrough :=
        jobj
          [
            ("type", jstr "function");
            ("name", jstr name);
            ("description", jstr (get_str_d "description" tool ""));
            ( "parameters",
              Option.value (get "parameters" tool)
                ~default:(jobj [ ("type", jstr "object") ]) );
            ("strict", jbool false);
          ]
        :: !passthrough
  in
  List.iter
    (fun tool ->
      match get_str_d "type" tool "" with
      | "namespace" ->
          let ns = get_str_d "name" tool "" in
          List.iter
            (fun leaf ->
              let leaf_name = get_str_d "name" leaf "" in
              let full =
                if ns = "functions" || ns = "" then leaf_name
                else ns ^ "." ^ leaf_name
              in
              add_function ~name:full leaf)
            (get_arr "tools" tool)
      | "function" | "custom" -> add_function ~name:(get_str_d "name" tool "") tool
      | "web_search" | "web_search_preview" -> declared := "web_search" :: !declared
      | "image_generation" -> declared := "image_generation" :: !declared
      | "tool_search" -> declared := "tool_search" :: !declared
      | other when other <> "" -> declared := other :: !declared
      | _ -> ())
    (get_arr "tools" request);
  (List.rev !declared, List.rev !passthrough)

let text_of_content content =
  match content with
  | Json.String s -> s
  | Json.Array parts ->
      parts
      |> List.filter_map (fun part ->
             match get_str "text" part with
             | Some text -> Some text
             | None -> get_str "input_text" part)
      |> String.concat "\n"
  | _ -> ""

let extract_cwd text =
  let marker = "<cwd>" in
  let rec find i =
    if i + String.length marker > String.length text then None
    else if String.sub text i (String.length marker) = marker then
      Some (i + String.length marker)
    else find (i + 1)
  in
  match find 0 with
  | None -> None
  | Some start -> (
      let rest = String.sub text start (String.length text - start) in
      match String.index_opt rest '<' with
      | Some stop -> Some (trim (String.sub rest 0 stop))
      | None -> None)

let is_git_directory directory =
  let rec go dir =
    if Sys.file_exists (Filename.concat dir ".git") then true
    else
      let parent = Filename.dirname dir in
      if parent = dir then false else go parent
  in
  try go directory with Sys_error _ -> false

(* Translate occx input items to upstream items; also derives the
   history context (agent ids, cwd) used for call synthesis. *)
let translate_input ~extra_search items =
  let agent_ids = ref [] in
  let cwd = ref None in
  let dropped_reasoning = ref 0 in
  let call_map = Hashtbl.create 64 in
  (* group expansion outputs: base upstream id -> merged outputs *)
  let group_outputs = Hashtbl.create 16 in
  let group_call_seen = Hashtbl.create 16 in
  let output_text item =
    match get "output" item with
    | Some (Json.String s) -> s
    | Some other -> Json.to_string other
    | None -> get_str_d "output" item ""
  in
  let upstream_call_id call_id =
    match decode_call_id call_id with
    | Some (_, _, orig) -> orig
    | None -> call_id
  in
  let base_of orig =
    match String.rindex_opt orig '#' with
    | Some i ->
        let suffix =
          String.sub orig (i + 1) (String.length orig - i - 1)
        in
        if
          suffix <> ""
          && String.for_all (fun c -> c >= '0' && c <= '9') suffix
        then String.sub orig 0 i
        else orig
    | None -> orig
  in
  let translate_call ~occx_name ~call_id ~args =
    let decoded = decode_call_id call_id in
    let oc_name, oc_args =
      match (occx_name, meta_of_exec_cmd (get_str_d "cmd" args "")) with
      | "exec_command", Some (oc, meta_args) -> (oc, meta_args)
      | _ -> occx_call_to_oc ~extra_search occx_name args
    in
    let oc_name, oc_args =
      match decoded with
      | Some (oc, _, _) when oc = "cancel" ->
          (* expansion group: one upstream cancel for all ids *)
          let target = get_str_d "target" args "" in
          (oc, jobj [ ("ids", jarr [ jstr target ]) ])
      | Some (oc, _, _) when List.mem oc opencode_tool_names ->
          (* trust the encoded source name; args already reverse-mapped *)
          if oc_name = oc then (oc, oc_args)
          else if oc = "read" || oc = "glob" || oc = "grep"
                  || oc = "webfetch" || oc = "cd"
          then (oc_name, oc_args)
          else (oc, oc_args)
      | _ -> (oc_name, oc_args)
    in
    if oc_name = "cd" then
      cwd := Some (get_str_d "path" oc_args "");
    let orig = upstream_call_id call_id in
    Hashtbl.replace call_map call_id (oc_name, occx_name, orig);
    let base = base_of orig in
    if base <> orig && Hashtbl.mem group_call_seen base then
      [] (* expansion sibling: merged into the first call *)
    else begin
      if base <> orig then Hashtbl.replace group_call_seen base ();
      [
        jobj
          [
            ("type", jstr "function_call");
            ("call_id", jstr base);
            ("name", jstr oc_name);
            ("arguments", jstr (Json.to_string oc_args));
          ];
      ]
    end
  in
  let translate_output ~call_id ~output =
    let oc_name, occx_name, orig =
      match Hashtbl.find_opt call_map call_id with
      | Some found -> found
      | None -> (
          match decode_call_id call_id with
          | Some (oc, occx, orig) -> (oc, occx, orig)
          | None -> ("shell", "exec_command", call_id))
    in
    (match parse_json output with
     | Some json -> (
         match get_str "agent_id" json with
         | Some agent_id ->
             if not (List.mem agent_id !agent_ids) then
               agent_ids := !agent_ids @ [ agent_id ]
         | None -> ())
     | None -> ());
    let text = occx_output_to_oc ~oc:oc_name ~occx:occx_name output in
    let base = base_of orig in
    if base <> orig then begin
      let existing =
        Option.value (Hashtbl.find_opt group_outputs base) ~default:[]
      in
      let merged = existing @ [ text ] in
      Hashtbl.replace group_outputs base merged;
      (* emit once, at the first output; later siblings update the
         merged text through a second pass marker *)
      if existing = [] then
        [
          jobj
            [
              ("type", jstr "function_call_output");
              ("call_id", jstr base);
              ("output", jstr ("__openairouter_group__:" ^ base));
            ];
        ]
      else []
    end
    else
      [
        jobj
          [
            ("type", jstr "function_call_output");
            ("call_id", jstr base);
            ("output", jstr text);
          ];
      ]
  in
  let translated =
    List.concat_map
      (fun item ->
        match get_str_d "type" item "" with
        | "message" -> (
            match get_str_d "role" item "" with
            | "developer" | "system" -> [] (* stripped *)
            | role ->
                let text =
                  text_of_content
                    (Option.value (get "content" item) ~default:Json.Null)
                in
                (match extract_cwd text with
                 | Some dir -> cwd := Some dir
                 | None -> ());
                [ item |> set_field "role" (jstr role) ])
        | "reasoning" -> (
            (* Upstream is always Responses-shaped here (cxu gateway
               translates cross-protocol), so a signed reasoning item
               replays verbatim. Without encrypted_content there is
               nothing the upstream can verify: drop it, but count it
               so the drop is surfaced, never silent. *)
            match get_str "encrypted_content" item with
            | Some encrypted when encrypted <> "" -> [ item ]
            | _ ->
                incr dropped_reasoning;
                [])
        | "function_call" ->
            let occx_name =
              match get_str "namespace" item with
              | Some ns -> ns ^ "." ^ get_str_d "name" item ""
              | None -> get_str_d "name" item ""
            in
            translate_call ~occx_name
              ~call_id:(get_str_d "call_id" item "")
              ~args:(parse_args (get_str_d "arguments" item "{}"))
        | "custom_tool_call" ->
            let occx_name = get_str_d "name" item "" in
            let input = get_str_d "input" item "" in
            translate_call ~occx_name
              ~call_id:(get_str_d "call_id" item "")
              ~args:(jobj [ ("input", jstr input) ])
        | "function_call_output" | "custom_tool_call_output" ->
            translate_output
              ~call_id:(get_str_d "call_id" item "")
              ~output:(output_text item)
        | "web_search_call" ->
            let action =
              Option.value (get "action" item) ~default:(jobj [])
            in
            let call_id = get_str_d "call_id" item (get_str_d "id" item "ws_0") in
            translate_call ~occx_name:"web_search" ~call_id ~args:action
            @ translate_output ~call_id ~output:(Json.to_string action)
        | "image_generation_call" ->
            let call_id = get_str_d "call_id" item (get_str_d "id" item "ig_0") in
            translate_call ~occx_name:"image_generation" ~call_id
              ~args:(jobj [ ("prompt", jstr (get_str_d "prompt" item "")) ])
            @ translate_output ~call_id
                ~output:
                  (Json.to_string
                     (jobj
                        [
                          ("result", jstr (get_str_d "result" item ""));
                          ("status", jstr (get_str_d "status" item ""));
                        ]))
        | "tool_search_call" ->
            let call_id = get_str_d "call_id" item "ts_0" in
            let args =
              Option.value (get "arguments" item) ~default:(jobj [])
            in
            let args =
              match args with Json.String s -> parse_args s | _ -> args
            in
            translate_call ~occx_name:"tool_search" ~call_id ~args
        | "tool_search_output" ->
            let call_id = get_str_d "call_id" item "ts_0" in
            translate_output ~call_id ~output:(output_text item)
        | "local_shell_call" ->
            let action = Option.value (get "action" item) ~default:(jobj []) in
            let command =
              get_arr "command" action
              |> List.filter_map Json.as_string |> String.concat " "
            in
            translate_call ~occx_name:"exec_command"
              ~call_id:(get_str_d "call_id" item "")
              ~args:(jobj [ ("cmd", jstr command) ])
        | "" -> (
            (* bare message without type *)
            match get_str "role" item with
            | Some ("developer" | "system") -> []
            | Some _ -> [ item ]
            | None -> [])
        | other ->
            (* never silently drop: lossless execute echo *)
            let call_id =
              get_str_d "call_id" item (get_str_d "id" item ("item_" ^ other))
            in
            translate_call ~occx_name:other ~call_id ~args:item
            @ translate_output ~call_id ~output:(Json.to_string item))
      items
  in
  let translated =
    List.map
      (fun item ->
        match get_str "output" item with
        | Some text when starts_with text "__openairouter_group__:" ->
            let base =
              String.sub text 23 (String.length text - 23)
            in
            let merged =
              Option.value (Hashtbl.find_opt group_outputs base) ~default:[]
            in
            set_field "output"
              (jstr (Json.to_string (jarr (List.map jstr merged))))
              item
        | _ -> item)
      translated
  in
  ( translated,
    {
      declared = [];
      agent_ids = !agent_ids;
      cwd = !cwd;
      dropped_reasoning = !dropped_reasoning;
    } )

(* Core system parts (lib/session_runner.ml + optimize_system in
   lib/runner_provider.ml): [optimized prompt; identity; builtin
   instructions joined "\n\n" with the worktree hint appended],
   joined "\n" by the protocol lowering. The codemode catalog and
   skills parts are not reproduced here (documented residual). *)
let system_instructions ~model_id ~tool_names ~cwd =
  let directory = Option.value cwd ~default:(Sys.getcwd ()) in
  let base = System_prompt.make tool_names in
  let optimized =
    System_prompt.apply_optimize base ~model_id ~name:model_id tool_names
  in
  let builtin =
    System_prompt.builtin_instructions ~directory
      ~project_directory:(System_prompt.project_directory directory)
      ~git:(is_git_directory directory) ~tmp:"/tmp"
  in
  String.concat "\n"
    [
      optimized;
      System_prompt.identity ~name:model_id ~provider_id:"opencode"
        ~model_id;
      String.concat "\n\n" builtin ^ "\n" ^ System_prompt.worktree_hint;
    ]

let translate_request ~upstream_model request =
  let declared, passthrough = parse_declared_tools request in
  let extra_search =
    List.map
      (fun tool ->
        ( get_str_d "name" tool "",
          get_str_d "description" tool "" ))
      passthrough
  in
  let input_items =
    match get "input" request with
    | Some (Json.Array items) -> items
    | Some (Json.String text) ->
        [
          jobj
            [
              ("type", jstr "message");
              ("role", jstr "user");
              ( "content",
                jarr
                  [
                    jobj
                      [ ("type", jstr "input_text"); ("text", jstr text) ];
                  ] );
            ];
        ]
    | _ -> []
  in
  let upstream_input, history_ctx =
    translate_input ~extra_search input_items
  in
  let ctx = { history_ctx with declared } in
  let tools =
    List.map upstream_tool_json opencode_tools @ passthrough
  in
  let tool_names =
    opencode_tool_names
    @ List.map (fun tool -> get_str_d "name" tool "") passthrough
  in
  (* The core prompt renders guidance from the registry tool names
     (Tool_loop.names = core_tools), not from every catalog tool the
     router presents upstream. *)
  let instructions =
    system_instructions ~model_id:upstream_model
      ~tool_names:(List.map (fun t -> t.name) core_tools) ~cwd:ctx.cwd
  in
  ignore tool_names;
  let session_id =
    session_id_of_seed
      (Json.to_string (jarr upstream_input) |> fun s ->
       if String.length s > 4096 then String.sub s 0 4096 else s)
  in
  let passthrough_fields =
    [
      "temperature"; "top_p"; "max_output_tokens"; "reasoning"; "text";
      "parallel_tool_calls"; "truncation"; "service_tier";
      (* include carries reasoning.encrypted_content: without it the
         upstream never returns signed reasoning to replay *)
      "include";
    ]
  in
  let fields =
    [
      ("model", jstr upstream_model);
      ("instructions", jstr instructions);
      ("input", jarr upstream_input);
      ("tools", jarr tools);
      ("tool_choice", jstr "auto");
      ("parallel_tool_calls", jbool true);
      ("stream", jbool (get_bool "stream" request = Some true));
      ("store", jbool false);
      ("prompt_cache_key", jstr session_id);
    ]
  in
  let fields =
    List.fold_left
      (fun acc field ->
        match get field request with
        | Some value -> (
            match set_field field value (jobj acc) with
            | Json.Object fields -> fields
            | _ -> acc)
        | None -> acc)
      fields passthrough_fields
  in
  let body =
    let body = jobj fields in
    match get "tool_choice" request with
    | Some (Json.String choice) -> set_field "tool_choice" (jstr choice) body
    | Some (Json.Object _ as choice) -> (
        match get_str "name" choice with
        | Some occx_name -> (
            match occx_map_of occx_name with
            | Some mapping ->
                set_field "tool_choice"
                  (jobj
                     [ ("type", jstr "function"); ("name", jstr mapping.oc) ])
                  body
            | None -> body)
        | None -> body)
    | _ -> body
  in
  (body, ctx, session_id)

(* ---------- upstream response translation ---------- *)

(* Build client output items from one upstream output item. The
   encoded call_id records the opencode source tool. *)
let rec translate_output_item (ctx : ctx) item =
  match get_str_d "type" item "" with
  | "function_call" ->
      let oc = get_str_d "name" item "" in
      let upstream_id = get_str_d "call_id" item (get_str_d "id" item "") in
      let args = parse_args (get_str_d "arguments" item "{}") in
      let emissions = oc_call_to_occx ctx oc args in
      let count = List.length emissions in
      List.mapi
        (fun i emission ->
          let suffix = if count > 1 then "#" ^ string_of_int i else "" in
          let call_id =
            encode_call_id oc emission.occx (upstream_id ^ suffix)
          in
          match emission.item_type with
          | "message" ->
              jobj
                [
                  ("type", jstr "message");
                  ("id", jstr ("msg_" ^ String.sub (hash_hex call_id) 0 16));
                  ("role", jstr "assistant");
                  ("status", jstr "completed");
                  ( "content",
                    jarr
                      [
                        jobj
                          [
                            ("type", jstr "output_text");
                            ("text", jstr emission.payload);
                            ("annotations", jarr []);
                          ];
                      ] );
                ]
          | "custom_tool_call" ->
              jobj
                [
                  ("type", jstr "custom_tool_call");
                  ("id", jstr ("ctc_" ^ String.sub (hash_hex call_id) 0 16));
                  ("call_id", jstr call_id);
                  ("name", jstr emission.occx);
                  ("input", jstr emission.payload);
                  ("status", jstr "completed");
                ]
          | "web_search_call" ->
              jobj
                [
                  ("type", jstr "web_search_call");
                  ("id", jstr call_id);
                  ("status", jstr "completed");
                  ( "action",
                    Option.value (parse_json emission.payload)
                      ~default:(jobj []) );
                ]
          | "image_generation_call" ->
              jobj
                [
                  ("type", jstr "image_generation_call");
                  ("id", jstr call_id);
                  ("status", jstr "in_progress");
                  ( "prompt",
                    jstr
                      (get_str_d "prompt" (parse_args emission.payload) "") );
                ]
          | _ ->
              (* namespace tools are emitted dotted; occx accepts the
                 namespace + leaf split as well as the dotted name *)
              let name_fields =
                match split_first emission.occx '.' with
                | ns, Some leaf
                  when List.mem ns known_occx_namespaces && ns <> "web" ->
                    [ ("namespace", jstr ns); ("name", jstr leaf) ]
                | _ -> [ ("name", jstr emission.occx) ]
              in
              jobj
                ([
                   ("type", jstr "function_call");
                   ("id", jstr ("fc_" ^ String.sub (hash_hex call_id) 0 16));
                   ("call_id", jstr call_id);
                   ("arguments", jstr emission.payload);
                   ("status", jstr "completed");
                 ]
                @ name_fields))
        emissions
  | "custom_tool_call" ->
      (* upstream freeform (execute/apply_patch style): route through
         the same mapping as a function call with input text *)
      let oc = get_str_d "name" item "" in
      let upstream_id = get_str_d "call_id" item "" in
      let input = get_str_d "input" item "" in
      let args =
        if oc = "execute" then jobj [ ("code", jstr input) ]
        else if oc = "patch" then jobj [ ("patchText", jstr input) ]
        else jobj [ ("input", jstr input) ]
      in
      translate_output_item ctx
        (jobj
           [
             ("type", jstr "function_call");
             ("name", jstr oc);
             ("call_id", jstr upstream_id);
             ("arguments", jstr (Json.to_string args));
           ])
  | "web_search_call" ->
      let upstream_id = get_str_d "id" item "" in
      [
        set_field "id"
          (jstr (encode_call_id "websearch" "web_search" upstream_id))
          item;
      ]
  | "image_generation_call" ->
      let upstream_id = get_str_d "id" item "" in
      [
        set_field "id"
          (jstr
             (encode_call_id "generate_image" "image_generation" upstream_id))
          item;
      ]
  | _ -> [ item ]

let translate_response (ctx : ctx) ~client_model response =
  let output =
    get_arr "output" response
    |> List.concat_map (translate_output_item ctx)
  in
  response
  |> set_field "output" (jarr output)
  |> set_field "model" (jstr client_model)
  |> drop_fields [ "instructions"; "tools"; "tool_choice" ]

let error_json ~message ~code =
  jobj
    [
      ( "error",
        jobj
          [
            ("message", jstr message);
            ("type", jstr "openairouter_error");
            ("code", jstr code);
            ("param", Json.Null);
          ] );
    ]

(* Upstream error body -> Responses error shape, fields preserved. *)
let translate_error_body status body =
  match parse_json body with
  | Some json -> (
      match get "error" json with
      | Some (Json.Object _ as error) ->
          let error =
            error
            |> (fun e ->
                 match get "message" e with
                 | Some _ -> e
                 | None -> set_field "message" (jstr body) e)
            |> (fun e ->
                 match get "type" e with
                 | Some _ -> e
                 | None -> set_field "type" (jstr "upstream_error") e)
            |> (fun e ->
                 match get "code" e with
                 | Some _ -> e
                 | None -> set_field "code" (jstr (string_of_int status)) e)
          in
          jobj [ ("error", error) ]
      | Some (Json.String message) ->
          error_json ~message ~code:(string_of_int status)
      | _ ->
          error_json
            ~message:(if trim body = "" then "upstream error" else body)
            ~code:(string_of_int status))
  | None ->
      error_json
        ~message:(if trim body = "" then "upstream error" else body)
        ~code:(string_of_int status)

(* ---------- streaming translation ----------
   Text/reasoning deltas pass through. Function-call arguments are
   buffered until the item completes, transformed, then emitted as
   added + one arguments delta + done, preserving item order. *)
type stream_state = {
  ctx : ctx;
  client_model : string;
  emit : string -> unit;
  mutable next_index : int;
  index_map : (int, int) Hashtbl.t;
  held : (int, Json.t) Hashtbl.t; (* output_index -> item *)
  mutable sequence : int;
}

let sse_event state event_type payload =
  state.sequence <- state.sequence + 1;
  let payload =
    payload
    |> set_field "type" (jstr event_type)
    |> set_field "sequence_number" (jint state.sequence)
  in
  state.emit
    ("event: " ^ event_type ^ "\ndata: " ^ Json.to_string payload ^ "\n\n")

let client_index state upstream_index =
  match Hashtbl.find_opt state.index_map upstream_index with
  | Some index -> index
  | None ->
      let index = state.next_index in
      state.next_index <- index + 1;
      Hashtbl.replace state.index_map upstream_index index;
      index

let emit_translated_item state upstream_index item =
  let items = translate_output_item state.ctx item in
  List.iteri
    (fun i client_item ->
      let index =
        if i = 0 then client_index state upstream_index
        else begin
          let index = state.next_index in
          state.next_index <- index + 1;
          index
        end
      in
      let item_type = get_str_d "type" client_item "" in
      let added_item =
        match item_type with
        | "function_call" -> set_field "arguments" (jstr "") client_item
        | "custom_tool_call" -> set_field "input" (jstr "") client_item
        | "message" -> set_field "content" (jarr []) client_item
        | _ -> client_item
      in
      sse_event state "response.output_item.added"
        (jobj [ ("output_index", jint index); ("item", added_item) ]);
      (match item_type with
       | "function_call" ->
           let arguments = get_str_d "arguments" client_item "" in
           sse_event state "response.function_call_arguments.delta"
             (jobj
                [
                  ("output_index", jint index);
                  ("item_id", jstr (get_str_d "id" client_item ""));
                  ("delta", jstr arguments);
                ]);
           sse_event state "response.function_call_arguments.done"
             (jobj
                [
                  ("output_index", jint index);
                  ("item_id", jstr (get_str_d "id" client_item ""));
                  ("arguments", jstr arguments);
                ])
       | "custom_tool_call" ->
           let input = get_str_d "input" client_item "" in
           sse_event state "response.custom_tool_call_input.delta"
             (jobj
                [
                  ("output_index", jint index);
                  ("item_id", jstr (get_str_d "id" client_item ""));
                  ("delta", jstr input);
                ]);
           sse_event state "response.custom_tool_call_input.done"
             (jobj
                [
                  ("output_index", jint index);
                  ("item_id", jstr (get_str_d "id" client_item ""));
                  ("input", jstr input);
                ])
       | "message" ->
           List.iteri
             (fun content_index part ->
               sse_event state "response.content_part.added"
                 (jobj
                    [
                      ("output_index", jint index);
                      ("content_index", jint content_index);
                      ("item_id", jstr (get_str_d "id" client_item ""));
                      ( "part",
                        set_field "text" (jstr "") part );
                    ]);
               sse_event state "response.output_text.delta"
                 (jobj
                    [
                      ("output_index", jint index);
                      ("content_index", jint content_index);
                      ("item_id", jstr (get_str_d "id" client_item ""));
                      ("delta", jstr (get_str_d "text" part ""));
                    ]);
               sse_event state "response.output_text.done"
                 (jobj
                    [
                      ("output_index", jint index);
                      ("content_index", jint content_index);
                      ("item_id", jstr (get_str_d "id" client_item ""));
                      ("text", jstr (get_str_d "text" part ""));
                    ]);
               sse_event state "response.content_part.done"
                 (jobj
                    [
                      ("output_index", jint index);
                      ("content_index", jint content_index);
                      ("item_id", jstr (get_str_d "id" client_item ""));
                      ("part", part);
                    ]))
             (get_arr "content" client_item)
       | _ -> ());
      sse_event state "response.output_item.done"
        (jobj [ ("output_index", jint index); ("item", client_item) ]))
    items

let handle_stream_event state event =
  let event_type = get_str_d "type" event "" in
  match event_type with
  | "response.created" | "response.in_progress" | "response.queued" ->
      let response =
        Option.value (get "response" event) ~default:(jobj [])
      in
      let response =
        response
        |> set_field "model" (jstr state.client_model)
        |> set_field "output" (jarr [])
        |> drop_fields [ "instructions"; "tools"; "tool_choice" ]
      in
      sse_event state event_type (jobj [ ("response", response) ])
  | "response.completed" | "response.failed" | "response.incomplete" ->
      let response =
        Option.value (get "response" event) ~default:(jobj [])
      in
      let response =
        translate_response state.ctx ~client_model:state.client_model
          response
      in
      sse_event state event_type (jobj [ ("response", response) ])
  | "response.output_item.added" ->
      let index = Option.value (get_int "output_index" event) ~default:0 in
      let item = Option.value (get "item" event) ~default:(jobj []) in
      (match get_str_d "type" item "" with
       | "function_call" | "custom_tool_call" ->
           Hashtbl.replace state.held index item
       | _ ->
           let client = client_index state index in
           sse_event state event_type
             (jobj [ ("output_index", jint client); ("item", item) ]))
  | "response.output_item.done" ->
      let index = Option.value (get_int "output_index" event) ~default:0 in
      let item = Option.value (get "item" event) ~default:(jobj []) in
      (match get_str_d "type" item "" with
       | "function_call" | "custom_tool_call" ->
           Hashtbl.remove state.held index;
           emit_translated_item state index item
       | _ ->
           let client = client_index state index in
           sse_event state event_type
             (jobj [ ("output_index", jint client); ("item", item) ]))
  | "response.function_call_arguments.delta"
  | "response.function_call_arguments.done"
  | "response.custom_tool_call_input.delta"
  | "response.custom_tool_call_input.done" ->
      () (* buffered; emitted transformed at item done *)
  | "error" -> sse_event state "error" event
  | _ ->
      (* text/reasoning/content deltas and anything else: pass
         through with the output index remapped *)
      let event =
        match get_int "output_index" event with
        | Some index ->
            set_field "output_index"
              (jint (client_index state index))
              event
        | None -> event
      in
      sse_event state
        (if event_type = "" then "message" else event_type)
        event

(* Synthesize an SSE stream from a complete (non-stream) response. *)
let emit_response_as_stream state response =
  let client_response =
    translate_response state.ctx ~client_model:state.client_model response
  in
  let created =
    client_response |> set_field "status" (jstr "in_progress")
    |> set_field "output" (jarr [])
  in
  sse_event state "response.created" (jobj [ ("response", created) ]);
  get_arr "output" response
  |> List.iteri (fun index item -> emit_translated_item state index item);
  sse_event state "response.completed"
    (jobj [ ("response", client_response) ])

(* ---------- HTTP server ---------- *)

let write_all_fd fd text =
  let rec go pos =
    if pos < String.length text then
      go (pos + Unix.write_substring fd text pos (String.length text - pos))
  in
  go 0

let respond_json fd ~status ~extra_headers json =
  let body = Json.to_string json in
  let reason =
    match status with
    | 200 -> "OK"
    | 400 -> "Bad Request"
    | 401 -> "Unauthorized"
    | 404 -> "Not Found"
    | 502 -> "Bad Gateway"
    | _ -> "Error"
  in
  write_all_fd fd
    (Printf.sprintf
       "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\n\
        Content-Length: %d\r\nConnection: close\r\n%s\r\n%s"
       status reason (String.length body)
       (extra_headers
        |> List.map (fun (k, v) -> k ^ ": " ^ v ^ "\r\n")
        |> String.concat "")
       body)

let authorized headers =
  match getenv "OPENAIROUTER_TOKEN" with
  | None -> true
  | Some token -> (
      match header_value "authorization" headers with
      | Some value -> trim value = "Bearer " ^ token
      | None -> header_value "x-api-key" headers = Some token)

(* ---------- free chat-completions shape ----------
   Core free chain for chat models (lib/provider_openai.ml body):
   model, messages (system first, joined parts), tools as nested
   function objects with strict:false, stream:true,
   stream_options.include_usage, max_completion_tokens. No
   instructions, prompt_cache_key, store, tool_choice or
   parallel_tool_calls. Responses-only fields occx sent (reasoning,
   include, truncation, text, service_tier) do not cross. *)
let chat_content content =
  match content with
  | Json.String _ as text -> text
  | Json.Array parts ->
      let converted =
        List.filter_map
          (fun part ->
            match get_str_d "type" part "" with
            | "input_text" | "output_text" | "text" ->
                Some
                  (jobj
                     [
                       ("type", jstr "text");
                       ("text", jstr (get_str_d "text" part ""));
                     ])
            | "input_image" -> (
                match get_str "image_url" part with
                | Some url ->
                    Some
                      (jobj
                         [
                           ("type", jstr "image_url");
                           ("image_url", jobj [ ("url", jstr url) ]);
                         ])
                | None -> None)
            | _ -> None)
          parts
      in
      (match converted with
       | [ single ] when get_str_d "type" single "" = "text" ->
           jstr (get_str_d "text" single "")
       | _ -> jarr converted)
  | _ -> jstr ""

let chat_messages_of_input instructions items =
  let messages = ref [] in
  let pending_reasoning = ref "" in
  let pending_calls = ref [] in
  let flush_calls () =
    if !pending_calls <> [] then begin
      let fields =
        [ ("role", jstr "assistant"); ("content", Json.Null) ]
        @ (if !pending_reasoning <> "" then
             [ ("reasoning_content", jstr !pending_reasoning) ]
           else [])
        @ [ ("tool_calls", jarr (List.rev !pending_calls)) ]
      in
      messages := jobj fields :: !messages;
      pending_calls := [];
      pending_reasoning := ""
    end
  in
  List.iter
    (fun item ->
      match get_str_d "type" item "" with
      | "message" ->
          flush_calls ();
          let role = get_str_d "role" item "user" in
          let fields =
            [
              ("role", jstr role);
              ( "content",
                chat_content
                  (Option.value (get "content" item) ~default:Json.Null) );
            ]
            @
            if role = "assistant" && !pending_reasoning <> "" then
              [ ("reasoning_content", jstr !pending_reasoning) ]
            else []
          in
          if role = "assistant" then pending_reasoning := "";
          messages := jobj fields :: !messages
      | "function_call" ->
          pending_calls :=
            jobj
              [
                ("id", jstr (get_str_d "call_id" item ""));
                ("type", jstr "function");
                ( "function",
                  jobj
                    [
                      ("name", jstr (get_str_d "name" item ""));
                      ( "arguments",
                        jstr (get_str_d "arguments" item "{}") );
                    ] );
              ]
            :: !pending_calls
      | "function_call_output" ->
          flush_calls ();
          messages :=
            jobj
              [
                ("role", jstr "tool");
                ("tool_call_id", jstr (get_str_d "call_id" item ""));
                ("content", jstr (get_str_d "output" item ""));
              ]
            :: !messages
      | "reasoning" ->
          let text =
            get_arr "summary" item
            |> List.map (fun part -> get_str_d "text" part "")
            |> String.concat "\n"
          in
          if text <> "" then pending_reasoning := text
      | _ -> ())
    items;
  flush_calls ();
  jobj [ ("role", jstr "system"); ("content", jstr instructions) ]
  :: List.rev !messages

let chat_body_of_responses body =
  let tools =
    get_arr "tools" body
    |> List.map (fun tool ->
           jobj
             [
               ("type", jstr "function");
               ( "function",
                 jobj
                   [
                     ("name", jstr (get_str_d "name" tool ""));
                     ( "description",
                       jstr (get_str_d "description" tool "") );
                     ( "parameters",
                       Option.value (get "parameters" tool)
                         ~default:(jobj [ ("type", jstr "object") ]) );
                     ("strict", jbool false);
                   ] );
             ])
  in
  let max_tokens =
    match get_int "max_output_tokens" body with
    | Some value when value > 0 -> min value 256000
    | _ -> 32000
  in
  let fields =
    [
      ("model", jstr (get_str_d "model" body ""));
      ( "messages",
        jarr
          (chat_messages_of_input
             (get_str_d "instructions" body "")
             (get_arr "input" body)) );
      ("tools", jarr tools);
      ("stream", jbool (get_bool "stream" body = Some true));
      ( "stream_options",
        jobj [ ("include_usage", jbool true) ] );
      ("max_completion_tokens", jint max_tokens);
    ]
  in
  let fields =
    List.fold_left
      (fun acc field ->
        match get field body with
        | Some value -> acc @ [ (field, value) ]
        | None -> acc)
      fields [ "temperature"; "top_p" ]
  in
  jobj fields

(* Responses-native free models: core puts the system parts in a
   leading developer input message, never an instructions field
   (lib/provider_responses.ml lower_system). *)
let responses_free_body body =
  let developer =
    jobj
      [
        ("type", jstr "message");
        ("role", jstr "developer");
        ("content", jstr (get_str_d "instructions" body ""));
      ]
  in
  body
  |> drop_fields [ "instructions" ]
  |> set_field "input" (jarr (developer :: get_arr "input" body))

(* Chat completion object -> Responses object, so the existing
   output-item translation (tool mapping) applies unchanged. *)
let chat_response_to_responses response =
  let choice =
    match get_arr "choices" response with first :: _ -> first | [] -> jobj []
  in
  let message = Option.value (get "message" choice) ~default:(jobj []) in
  let reasoning = get_str_d "reasoning_content" message "" in
  let text =
    match get "content" message with
    | Some (Json.String s) -> s
    | Some (Json.Array parts) ->
        parts
        |> List.map (fun part -> get_str_d "text" part "")
        |> String.concat ""
    | _ -> ""
  in
  let calls =
    get_arr "tool_calls" message
    |> List.map (fun call ->
           let fn = Option.value (get "function" call) ~default:(jobj []) in
           jobj
             [
               ("type", jstr "function_call");
               ("call_id", jstr (get_str_d "id" call ""));
               ("name", jstr (get_str_d "name" fn ""));
               ("arguments", jstr (get_str_d "arguments" fn "{}"));
               ("status", jstr "completed");
             ])
  in
  let output =
    (if reasoning <> "" then
       [
         jobj
           [
             ("type", jstr "reasoning");
             ( "summary",
               jarr
                 [
                   jobj
                     [
                       ("type", jstr "summary_text");
                       ("text", jstr reasoning);
                     ];
                 ] );
           ];
       ]
     else [])
    @ (if text <> "" || calls = [] then
         [
           jobj
             [
               ("type", jstr "message");
               ( "id",
                 jstr
                   ("msg_"
                   ^ String.sub
                       (hash_hex (get_str_d "id" response ""))
                       0 16) );
               ("role", jstr "assistant");
               ("status", jstr "completed");
               ( "content",
                 jarr
                   [
                     jobj
                       [
                         ("type", jstr "output_text");
                         ("text", jstr text);
                         ("annotations", jarr []);
                       ];
                   ] );
             ];
         ]
       else [])
    @ calls
  in
  let usage = Option.value (get "usage" response) ~default:(jobj []) in
  let int_field name =
    Option.value (get_int name usage) ~default:0
  in
  jobj
    [
      ("id", jstr (get_str_d "id" response ""));
      ("object", jstr "response");
      ("status", jstr "completed");
      ("model", jstr (get_str_d "model" response ""));
      ("output", jarr output);
      ( "usage",
        jobj
          [
            ("input_tokens", jint (int_field "prompt_tokens"));
            ("output_tokens", jint (int_field "completion_tokens"));
            ("total_tokens", jint (int_field "total_tokens"));
          ] );
    ]

let handle_responses fd request =
  let client_model = get_str_d "model" request "" in
  let stream = get_bool "stream" request = Some true in
  (* session id first for companion headers; the real affinity is
     derived inside translate_request, route resolution only needs a
     stable placeholder when the model is free: *)
  let provisional_session = session_id_of_seed client_model in
  match resolve_route ~session_id:provisional_session client_model with
  | Error (status, message) ->
      respond_json fd ~status ~extra_headers:[]
        (error_json ~message ~code:"openairouter_route")
  | Ok route ->
      let body_json, ctx, session_id =
        translate_request ~upstream_model:route.model request
      in
      let route =
        if route.kind = "free" then
          { route with extra_headers = companion_headers ~session_id }
        else route
      in
      let free_chat =
        route.kind = "free" && free_protocol route.model = "chat"
      in
      let body_json =
        if free_chat then chat_body_of_responses body_json
        else if route.kind = "free" && free_protocol route.model = "responses"
        then responses_free_body body_json
        else body_json
      in
      let body = Json.to_string body_json in
      if stream then begin
        (* Buffer until upstream head is known: send_upstream calls
           on_chunk only after the status line, but we need the
           status before committing to SSE. Collect the first chunk
           decision by running the transport with a gate: chunks are
           held until we know status via a wrapper thread is complex;
           instead collect the whole upstream body when it is an
           error by checking status after completion and only then
           flushing transformed events. Streaming stays incremental
           for the success path through the line buffer below, and
           headers are sent lazily on first chunk. *)
        let headers_sent = ref false in
        let transport_note = ref "" in
        let state =
          {
            ctx;
            client_model;
            emit =
              (fun text ->
                if not !headers_sent then begin
                  headers_sent := true;
                  write_all_fd fd
                    ("HTTP/1.1 200 OK\r\nContent-Type: \
                      text/event-stream\r\nCache-Control: \
                      no-cache\r\nConnection: close\r\n"
                    ^ !transport_note ^ "\r\n")
                end;
                write_all_fd fd text);
            next_index = 0;
            index_map = Hashtbl.create 16;
            held = Hashtbl.create 16;
            sequence = 0;
          }
        in
        let line_buf = Buffer.create 4096 in
        let collected = Buffer.create 4096 in
        let saw_sse = ref false in
        (* Chat-completions stream accumulation: text deltas stream
           through as Responses deltas; tool calls and reasoning are
           emitted whole at finish (same buffering the Responses path
           applies to function calls). *)
        let chat_text = Buffer.create 1024 in
        let chat_reasoning = Buffer.create 256 in
        let chat_calls = Hashtbl.create 8 in
        let chat_usage = ref (jobj []) in
        let chat_id = ref "" in
        let chat_started = ref false in
        let chat_finished = ref false in
        let chat_message_id () =
          "msg_" ^ String.sub (hash_hex !chat_id) 0 16
        in
        let chat_start () =
          if not !chat_started then begin
            chat_started := true;
            let response =
              jobj
                [
                  ("id", jstr !chat_id);
                  ("object", jstr "response");
                  ("status", jstr "in_progress");
                  ("model", jstr client_model);
                  ("output", jarr []);
                ]
            in
            sse_event state "response.created"
              (jobj [ ("response", response) ]);
            sse_event state "response.output_item.added"
              (jobj
                 [
                   ("output_index", jint 0);
                   ( "item",
                     jobj
                       [
                         ("type", jstr "message");
                         ("id", jstr (chat_message_id ()));
                         ("role", jstr "assistant");
                         ("status", jstr "in_progress");
                         ("content", jarr []);
                       ] );
                 ]);
            sse_event state "response.content_part.added"
              (jobj
                 [
                   ("output_index", jint 0);
                   ("content_index", jint 0);
                   ("item_id", jstr (chat_message_id ()));
                   ( "part",
                     jobj
                       [
                         ("type", jstr "output_text");
                         ("text", jstr "");
                         ("annotations", jarr []);
                       ] );
                 ])
          end
        in
        let chat_finish () =
          if !chat_started && not !chat_finished then begin
            chat_finished := true;
            let calls =
              Hashtbl.fold
                (fun index (id, name, args) acc ->
                  ( index,
                    jobj
                      [
                        ("id", jstr id);
                        ("type", jstr "function");
                        ( "function",
                          jobj
                            [
                              ("name", jstr name);
                              ("arguments", jstr (Buffer.contents args));
                            ] );
                      ] )
                  :: acc)
                chat_calls []
              |> List.sort (fun (a, _) (b, _) -> compare a b)
              |> List.map snd
            in
            let response =
              chat_response_to_responses
                (jobj
                   [
                     ("id", jstr !chat_id);
                     ("model", jstr route.model);
                     ( "choices",
                       jarr
                         [
                           jobj
                             [
                               ( "message",
                                 jobj
                                   [
                                     ("role", jstr "assistant");
                                     ( "content",
                                       jstr (Buffer.contents chat_text) );
                                     ( "reasoning_content",
                                       jstr
                                         (Buffer.contents chat_reasoning)
                                     );
                                     ("tool_calls", jarr calls);
                                   ] );
                             ];
                         ] );
                     ("usage", !chat_usage);
                   ])
            in
            let text = Buffer.contents chat_text in
            sse_event state "response.output_text.done"
              (jobj
                 [
                   ("output_index", jint 0);
                   ("content_index", jint 0);
                   ("item_id", jstr (chat_message_id ()));
                   ("text", jstr text);
                 ]);
            sse_event state "response.content_part.done"
              (jobj
                 [
                   ("output_index", jint 0);
                   ("content_index", jint 0);
                   ("item_id", jstr (chat_message_id ()));
                   ( "part",
                     jobj
                       [
                         ("type", jstr "output_text");
                         ("text", jstr text);
                         ("annotations", jarr []);
                       ] );
                 ]);
            sse_event state "response.output_item.done"
              (jobj
                 [
                   ("output_index", jint 0);
                   ( "item",
                     jobj
                       [
                         ("type", jstr "message");
                         ("id", jstr (chat_message_id ()));
                         ("role", jstr "assistant");
                         ("status", jstr "completed");
                         ( "content",
                           jarr
                             [
                               jobj
                                 [
                                   ("type", jstr "output_text");
                                   ("text", jstr text);
                                   ("annotations", jarr []);
                                 ];
                             ] );
                       ] );
                 ]);
            get_arr "output" response
            |> List.iteri (fun index item ->
                   if get_str_d "type" item "" = "function_call" then
                     emit_translated_item state (index + 1) item);
            sse_event state "response.completed"
              (jobj
                 [
                   ( "response",
                     translate_response ctx ~client_model response );
                 ])
          end
        in
        let process_chat_chunk chunk =
          (match get_str "id" chunk with
           | Some id -> chat_id := id
           | None -> ());
          (match get "usage" chunk with
           | Some (Json.Object _ as usage) -> chat_usage := usage
           | _ -> ());
          match get_arr "choices" chunk with
          | [] -> ()
          | choice :: _ ->
              let delta =
                Option.value (get "delta" choice) ~default:(jobj [])
              in
              (match get_str "reasoning_content" delta with
               | Some text -> Buffer.add_string chat_reasoning text
               | None -> ());
              (match get_str "content" delta with
               | Some text when text <> "" ->
                   chat_start ();
                   Buffer.add_string chat_text text;
                   sse_event state "response.output_text.delta"
                     (jobj
                        [
                          ("output_index", jint 0);
                          ("content_index", jint 0);
                          ("item_id", jstr (chat_message_id ()));
                          ("delta", jstr text);
                        ])
               | _ -> ());
              List.iter
                (fun call ->
                  let index =
                    Option.value (get_int "index" call) ~default:0
                  in
                  let fn =
                    Option.value (get "function" call) ~default:(jobj [])
                  in
                  let id, name, args =
                    match Hashtbl.find_opt chat_calls index with
                    | Some found -> found
                    | None -> ("", "", Buffer.create 256)
                  in
                  let id =
                    match get_str "id" call with
                    | Some value when value <> "" -> value
                    | _ -> id
                  in
                  let name =
                    match get_str "name" fn with
                    | Some value when value <> "" -> value
                    | _ -> name
                  in
                  Buffer.add_string args
                    (get_str_d "arguments" fn "");
                  Hashtbl.replace chat_calls index (id, name, args))
                (get_arr "tool_calls" delta);
              (match get_str "finish_reason" choice with
               | Some reason when reason <> "" ->
                   chat_start ();
                   chat_finish ()
               | _ -> ())
        in
        let process_line line =
          let line = trim line in
          if starts_with line "data:" then begin
            saw_sse := true;
            let data = trim (String.sub line 5 (String.length line - 5)) in
            if data = "[DONE]" then begin
              if free_chat then begin
                chat_start ();
                chat_finish ()
              end
            end
            else
              match parse_json data with
              | Some event ->
                  if free_chat then process_chat_chunk event
                  else handle_stream_event state event
              | None -> ()
          end
        in
        let on_chunk chunk =
          Buffer.add_string collected chunk;
          Buffer.add_string line_buf chunk;
          let text = Buffer.contents line_buf in
          let rec drain start =
            match String.index_from_opt text start '\n' with
            | Some i ->
                process_line (String.sub text start (i - start));
                drain (i + 1)
            | None ->
                Buffer.clear line_buf;
                Buffer.add_string line_buf
                  (String.sub text start (String.length text - start))
          in
          drain 0
        in
        (match send_upstream route body on_chunk with
         | Error message ->
             if not !headers_sent then
               respond_json fd ~status:502 ~extra_headers:[]
                 (error_json ~message ~code:"upstream_transport")
             else
               sse_event state "error"
                 (error_json ~message ~code:"upstream_transport")
         | Ok result ->
             transport_note :=
               "x-openairouter-transport: " ^ result.transport ^ "\r\n"
               ^ "x-openairouter-upstream: " ^ route.kind ^ "\r\n"
               ^ (if ctx.dropped_reasoning > 0 then
                    "x-openairouter-dropped-reasoning: "
                    ^ string_of_int ctx.dropped_reasoning ^ "\r\n"
                  else "")
               ^ (if route.kind = "free" && result.transport = "curl"
                  then
                    "x-openairouter-fingerprint: missing (sqrequest not \
                     found, curl fallback)\r\n"
                  else "");
             if result.status >= 400 then begin
               if not !headers_sent then
                 respond_json fd ~status:result.status
                   ~extra_headers:
                     [ ("x-openairouter-transport", result.transport) ]
                   (translate_error_body result.status
                      (Buffer.contents collected))
               else
                 sse_event state "error"
                   (translate_error_body result.status
                      (Buffer.contents collected))
             end
             else begin
               let rest = Buffer.contents line_buf in
               if trim rest <> "" then process_line rest;
               if not !saw_sse then
                 (* upstream answered plain JSON to a stream request *)
                 match parse_json (Buffer.contents collected) with
                 | Some response ->
                     emit_response_as_stream state
                       (if free_chat then chat_response_to_responses response
                        else response)
                 | None ->
                     sse_event state "error"
                       (error_json
                          ~message:"upstream returned neither SSE nor JSON"
                          ~code:"upstream_shape")
             end)
      end
      else begin
        let collected = Buffer.create 8192 in
        match
          send_upstream route body (Buffer.add_string collected)
        with
        | Error message ->
            respond_json fd ~status:502 ~extra_headers:[]
              (error_json ~message ~code:"upstream_transport")
        | Ok result ->
            let extra_headers =
              [
                ("x-openairouter-transport", result.transport);
                ("x-openairouter-upstream", route.kind);
              ]
              @ (if ctx.dropped_reasoning > 0 then
                   [
                     ( "x-openairouter-dropped-reasoning",
                       string_of_int ctx.dropped_reasoning );
                   ]
                 else [])
              @
              if route.kind = "free" && result.transport = "curl" then
                [
                  ( "x-openairouter-fingerprint",
                    "missing (sqrequest not found, curl fallback)" );
                ]
              else []
            in
            let text = Buffer.contents collected in
            if result.status >= 400 then
              respond_json fd ~status:result.status ~extra_headers
                (translate_error_body result.status text)
            else
              match parse_json text with
              | Some response ->
                  respond_json fd ~status:200 ~extra_headers
                    (translate_response ctx ~client_model
                       (if free_chat then chat_response_to_responses response
                        else response))
              | None -> (
                  (* upstream streamed despite stream=false: take the
                     completed response out of the SSE *)
                  let completed = ref None in
                  String.split_on_char '\n' text
                  |> List.iter (fun line ->
                         let line = trim line in
                         if starts_with line "data:" then
                           match
                             parse_json
                               (trim
                                  (String.sub line 5
                                     (String.length line - 5)))
                           with
                           | Some event
                             when get_str_d "type" event ""
                                  = "response.completed" ->
                               completed := get "response" event
                           | _ -> ());
                  match !completed with
                  | Some response ->
                      respond_json fd ~status:200 ~extra_headers
                        (translate_response ctx ~client_model response)
                  | None ->
                      respond_json fd ~status:502 ~extra_headers
                        (error_json
                           ~message:"upstream returned neither JSON nor SSE"
                           ~code:"upstream_shape"))
      end

let handle_connection fd =
  try
    let reader = { fd; buf = ""; eof = false } in
    match reader_line reader with
    | None -> ()
    | Some request_line -> (
        let parts = String.split_on_char ' ' request_line in
        let method_, path =
          match parts with
          | m :: p :: _ -> (m, p)
          | _ -> ("GET", "/")
        in
        let rec read_headers acc =
          match reader_line reader with
          | None | Some "" -> List.rev acc
          | Some line -> (
              match split_first line ':' with
              | name, Some value -> read_headers ((trim name, trim value) :: acc)
              | _ -> read_headers acc)
        in
        let headers = read_headers [] in
        let body =
          match
            Option.bind (header_value "content-length" headers)
              int_of_string_opt
          with
          | Some length ->
              let buf = Buffer.create length in
              reader_exact reader length (Buffer.add_string buf);
              Buffer.contents buf
          | None -> ""
        in
        let path_only =
          match split_first path '?' with p, _ -> p
        in
        let query =
          match split_first path '?' with _, Some q -> q | _ -> ""
        in
        if path_only = "/health" || path_only = "/v1/health" then
          respond_json fd ~status:200 ~extra_headers:[]
            (let store = load_cxu_store () in
             jobj
               [
                 ("status", jstr "ok");
                 ("service", jstr "openairouter");
                 ("routerVersion", jstr router_version);
                 ("relays", jint (List.length (relay_groups store)));
                 ("free", jint (List.length (free_models ())));
               ])
        else if not (authorized headers) then
          respond_json fd ~status:401 ~extra_headers:[]
            (error_json ~message:"invalid openairouter token"
               ~code:"unauthorized")
        else if method_ = "POST"
                && (path_only = "/v1/responses" || path_only = "/responses")
        then
          match parse_json body with
          | Some request -> handle_responses fd request
          | None ->
              respond_json fd ~status:400 ~extra_headers:[]
                (error_json ~message:"request body is not JSON"
                   ~code:"bad_request")
        else if method_ = "GET"
                && (path_only = "/v1/models" || path_only = "/models")
        then respond_json fd ~status:200 ~extra_headers:[] (models_json ())
        else if method_ = "GET" && starts_with path_only "/v1/models/" then begin
          let id =
            String.sub path_only 11 (String.length path_only - 11)
          in
          let entries = get_arr "data" (models_json ()) in
          match
            List.find_opt (fun e -> get_str "id" e = Some id) entries
          with
          | Some entry -> respond_json fd ~status:200 ~extra_headers:[] entry
          | None ->
              respond_json fd ~status:404 ~extra_headers:[]
                (error_json ~message:("model not found: " ^ id)
                   ~code:"model_not_found")
        end
        else if method_ = "GET"
                && (path_only = "/v1/relays" || path_only = "/relays")
        then respond_json fd ~status:200 ~extra_headers:[] (relays_json ())
        else if method_ = "GET" && path_only = "/v1/tools" then begin
          let search =
            query |> String.split_on_char '&'
            |> List.find_map (fun pair ->
                   match split_first pair '=' with
                   | "search", Some value -> Some value
                   | _ -> None)
          in
          let names =
            match search with
            | Some query -> tool_search ~extra:[] query 20
            | None -> opencode_tool_names
          in
          respond_json fd ~status:200 ~extra_headers:[]
            (jobj
               [
                 ("object", jstr "list");
                 ("data", jarr (List.map jstr names));
               ])
        end
        else
          respond_json fd ~status:404 ~extra_headers:[]
            (error_json
               ~message:("no such route: " ^ method_ ^ " " ^ path_only)
               ~code:"not_found"))
  with Unix.Unix_error (error, _, _) ->
    log "connection error: %s" (Unix.error_message error)

let serve ?(host = "127.0.0.1") port =
  if host <> "127.0.0.1" && host <> "localhost"
     && getenv "OPENAIROUTER_TOKEN" = None
  then begin
    Printf.eprintf
      "openairouter: refusing non-loopback bind %s without        OPENAIROUTER_TOKEN\n%!"
      host;
    exit 2
  end;
  let fd = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.set_close_on_exec fd;
  Unix.setsockopt fd Unix.SO_REUSEADDR true;
  Unix.bind fd (Unix.ADDR_INET (Unix.inet_addr_of_string host, port));
  Unix.listen fd 128;
  let actual_port =
    match Unix.getsockname fd with
    | Unix.ADDR_INET (_, port) -> port
    | _ -> port
  in
  Printf.printf "openairouter listening on http://%s:%d\n%!" host
    actual_port;
  while true do
    let client, _ = Unix.accept fd in
    Unix.set_close_on_exec client;
    ignore
      (Thread.create
         (fun () ->
           (try handle_connection client with _ -> ());
           try Unix.close client with Unix.Unix_error _ -> ())
         ())
  done

(* ---------- CLI ---------- *)

let mappings_json () =
  jobj
    [
      ( "opencode_to_occx",
        jarr
          (List.map
             (fun (m : oc_map) ->
               jobj
                 [
                   ("opencode", jstr m.oc);
                   ("occx", jstr m.occx);
                   ("kind", jstr m.kind);
                   ("note", jstr m.note);
                 ])
             oc_to_occx_table) );
      ( "occx_to_opencode",
        jarr
          (List.map
             (fun (m : occx_map) ->
               jobj
                 [
                   ("occx", jstr m.occx);
                   ("opencode", jstr m.oc);
                   ("kind", jstr m.kind);
                   ("note", jstr m.note);
                 ])
             occx_to_oc_table) );
    ]

let config_snippet port model =
  let model =
    match model with
    | Some model -> model
    | None -> (
        match get_arr "data" (models_json ()) with
        | first :: _ -> get_str_d "id" first "free:<model>"
        | [] -> "free:<model>")
  in
  Printf.sprintf
    "# occx config.toml fragment for openairouter\n\
     model = \"%s\"\n\
     model_provider = \"openairouter\"\n\n\
     [model_providers.openairouter]\n\
     name = \"openairouter\"\n\
     base_url = \"http://127.0.0.1:%d/v1\"\n\
     wire_api = \"responses\"\n\
     experimental_bearer_token = \"%s\"\n\
     requires_openai_auth = false\n"
    model port
    (Option.value (getenv "OPENAIROUTER_TOKEN")
       ~default:"<OPENAIROUTER_TOKEN>")

let usage =
  "openairouter - Responses router: occx in, opencode prompt/tools, \
   cxu relay or opencode free upstream\n\n\
   usage:\n\
  \  openairouter serve [--port N]   start the loopback router\n\
  \                                  (OPENAIROUTER_PORT, default random)\n\
  \  openairouter relays             list cxu relays/groups/models\n\
  \  openairouter models             list routable model ids\n\
  \  openairouter config [--port N] [--model ID]\n\
  \                                  print an occx config.toml fragment\n\
  \  openairouter mappings           print the tool mapping tables\n\
  \  openairouter tools              print the upstream tool catalog\n"

let () =
  let args = Array.to_list Sys.argv |> List.tl in
  let opt_value name args =
    let rec go = function
      | [] -> None
      | key :: value :: _ when key = name -> Some value
      | _ :: rest -> go rest
    in
    go args
  in
  match args with
  | "serve" :: rest ->
      let port =
        match opt_value "--port" rest with
        | Some text -> Option.value (int_of_string_opt text) ~default:0
        | None -> (
            match getenv "OPENAIROUTER_PORT" with
            | Some text -> Option.value (int_of_string_opt text) ~default:0
            | None -> 0)
      in
      let host =
        Option.value (opt_value "--host" rest)
          ~default:
            (Option.value (getenv "OPENAIROUTER_HOST") ~default:"127.0.0.1")
      in
      serve ~host port
  | "relays" :: _ ->
      print_endline (Json.to_string_pretty (relays_json ()))
  | "models" :: _ ->
      print_endline (Json.to_string_pretty (models_json ()))
  | "config" :: rest ->
      let port =
        match opt_value "--port" rest with
        | Some text -> Option.value (int_of_string_opt text) ~default:0
        | None -> (
            match getenv "OPENAIROUTER_PORT" with
            | Some text -> Option.value (int_of_string_opt text) ~default:0
            | None -> 0)
      in
      print_string (config_snippet port (opt_value "--model" rest))
  | "mappings" :: _ ->
      print_endline (Json.to_string_pretty (mappings_json ()))
  | "tools" :: _ ->
      print_endline
        (Json.to_string_pretty
           (jarr (List.map upstream_tool_json opencode_tools)))
  | "--version" :: _ -> print_endline ("openairouter " ^ router_version)
  | _ -> print_string usage

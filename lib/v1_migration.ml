(* V1 session migration, mirroring
   packages/core/src/database/v1-migration.bun.ts: the
   [transformSession] projection of legacy [message]/[part] rows
   into [session_message] rows, the resumable [run] that copies
   legacy [session] rows into [session_v2] (plus the previous V2
   [opencode-next.db] import), and [status].

   The original runs [run] forked at layer startup and tracks
   runtime progress in memory; here [run] is synchronous and the
   runtime state is module state updated through the same
   progress labels, with directory resolution injected (the
   original resolves through Project.Service with a 5 second
   timeout; [resolve_directory] returning [None] is that timeout
   or any failure, keeping the session under global).

   Duck-db phase 20: with [--db duck] the legacy [session]/
   [message]/[part] (and [opencode-next.db]) rows are still read
   from their sqlite source files -- that is where v1 data
   lives -- but every target write (migration state in kv,
   project, session_v2, session_message, event_sequence, the
   event clear) goes to the shared duck file instead of back
   into the sqlite database, and the source file is not
   written (no BEGIN/COMMIT, no DROP of
   [migration_v1_api_message]; the completed state in duck kv
   is what stops a rerun).  Duck writes are not one sqlite
   transaction: the resume cursor is written after each
   session lands and every per-session step is idempotent
   (insert-or-ignore session, delete+reinsert projected
   messages, insert-ignore API messages), so a crash mid-
   session reprocesses that session on the next run instead
   of skipping it.  Explicit sqlite path is unchanged.

   Phase 173 (delete sqlite fallback, third cut): both
   foreign sources -- the legacy v1 tables under duck and
   opencode-next.db under either backend -- are read
   through the native Sqlite_file reader into a rendered
   snapshot, not through a spawned sqlite3 child. *)

type source_message = {
  id : string;
  session_id : string;
  time_created : int;
  time_updated : int;
  data : string;
}

type source_part = {
  part_id : string;
  message_id : string;
  part_session_id : string;
  part_time_created : int;
  part_time_updated : int;
  part_data : string;
}

type warning = {
  reason : string;
  session_id : string;
  message_id : string option;
  part_id : string option;
  observed_type : string option;
}

type projected = {
  id : string;
  session_id : string;
  type_ : string;
  seq : int;
  time_created : int;
  time_updated : int;
  data : Json.t;
}

type session_update = {
  agent : string option;
  model : Json.t option;
  cost : float;
  tokens_input : float;
  tokens_output : float;
  tokens_reasoning : float;
  tokens_cache_read : float;
  tokens_cache_write : float;
}

type transform_result = {
  messages : projected list;
  session : session_update;
  watermark : int;
  warnings : warning list;
}

type progress = {
  label : string;
  numerator : int option;
  denominator : int option;
}

type status =
  | Required
  | Completed
  | Running of progress
  | Error of string

let status_to_json = function
  | Required -> Json.Object [ ("status", Json.String "required") ]
  | Completed -> Json.Object [ ("status", Json.String "completed") ]
  | Running progress ->
      Json.Object
        [
          ("status", Json.String "running");
          ( "progress",
            Json.Object
              ([ ("label", Json.String progress.label) ]
               @ (match progress.numerator with
                  | Some n ->
                      [ ("numerator", Json.Number (string_of_int n)) ]
                  | None -> [])
               @ (match progress.denominator with
                  | Some n ->
                      [ ("denominator", Json.Number (string_of_int n)) ]
                  | None -> [])) );
        ]
  | Error error ->
      Json.Object
        [ ("status", Json.String "error"); ("error", Json.String error) ]

let migration_state_key = "migration.v1-v2"
let event_delete_batch_size = 1000
let global_project_id = "global"

(* --- JSON helpers --- *)

let field name value = Json.find name value
let fstring name value = Option.bind (field name value) Json.as_string
let fbool name value = Option.bind (field name value) Json.as_bool
let ffloat name value = Option.bind (field name value) Json.as_float
let fint name value = Option.bind (field name value) Json.as_int

let is_object = function Json.Object _ -> true | _ -> false

let nonneg_int name value =
  match fint name value with
  | Some n when n >= 0 -> Some n
  | _ -> None

let json_int n = Json.Number (string_of_int n)

let json_float value =
  if Float.is_integer value && abs_float value < 9.007199254740992e15 then
    Json.Number (string_of_int (int_of_float value))
  else Json.Number (Printf.sprintf "%.15g" value)

let opt_field name encode = function
  | None -> []
  | Some value -> [ (name, encode value) ]

let starts_with prefix value =
  String.length value >= String.length prefix
  && String.sub value 0 (String.length prefix) = prefix

(* --- SessionV1 decode (schema/src/v1/session.ts) --- *)

(* Only the fields the projection reads are validated, with the
   schema's required/optional shape: a row that does not decode is
   skipped with a warning, never failing the session. *)
type user_info = {
  agent : string;
  model_provider : string;
  model_id : string;
  model_variant : string option;
}

type assistant_info = {
  parent_id : string;
  model_id : string;
  provider_id : string;
  agent : string;
  summary : bool option;
  cost : float;
  tokens_input : float;
  tokens_output : float;
  tokens_reasoning : float;
  tokens_cache_read : float;
  tokens_cache_write : float;
  variant : string option;
  finish : string option;
  error : Json.t option;
  time_completed : int option;
}

type v1_message = User of user_info | Assistant of assistant_info

let decode_error value =
  match (fstring "name" value, field "data" value) with
  | Some name, Some (Json.Object _ as data) ->
      let valid =
        match name with
        | "MessageOutputLengthError" -> true
        | "ProviderAuthError" ->
            fstring "providerID" data <> None
            && fstring "message" data <> None
        | "MessageAbortedError" | "ContextOverflowError"
        | "ContentFilterError" ->
            fstring "message" data <> None
        | "UnknownError" -> fstring "message" data <> None
        | "StructuredOutputError" ->
            fstring "message" data <> None
            && nonneg_int "retries" data <> None
        | "APIError" ->
            fstring "message" data <> None && fbool "isRetryable" data <> None
        | _ -> false
      in
      if valid then Some value else None
  | _ -> None

let decode_message value =
  match fstring "role" value with
  | Some "user" -> (
      let time = field "time" value in
      let model = field "model" value in
      match
        ( Option.bind time (ffloat "created"),
          fstring "agent" value,
          Option.bind model (fstring "providerID"),
          Option.bind model (fstring "modelID") )
      with
      | Some created, Some agent, Some provider, Some model_id
        when created >= 0. ->
          Some
            (User
               {
                 agent;
                 model_provider = provider;
                 model_id;
                 model_variant = Option.bind model (fstring "variant");
               })
      | _ -> None)
  | Some "assistant" -> (
      let time = field "time" value in
      let tokens = field "tokens" value in
      let cache = Option.bind tokens (field "cache") in
      let error =
        match field "error" value with
        | None -> Some None
        | Some error -> Option.map Option.some (decode_error error)
      in
      match
        ( Option.bind time (nonneg_int "created"),
          fstring "parentID" value,
          fstring "modelID" value,
          fstring "providerID" value,
          fstring "mode" value,
          fstring "agent" value,
          Option.bind (field "path" value) (fstring "cwd"),
          Option.bind (field "path" value) (fstring "root"),
          ffloat "cost" value,
          Option.bind tokens (ffloat "input"),
          Option.bind tokens (ffloat "output"),
          Option.bind tokens (ffloat "reasoning"),
          Option.bind cache (ffloat "read"),
          Option.bind cache (ffloat "write"),
          error )
      with
      | ( Some _,
          Some parent_id,
          Some model_id,
          Some provider_id,
          Some _,
          Some agent,
          Some _,
          Some _,
          Some cost,
          Some tokens_input,
          Some tokens_output,
          Some tokens_reasoning,
          Some tokens_cache_read,
          Some tokens_cache_write,
          Some error )
        when starts_with "msg" parent_id ->
          Some
            (Assistant
               {
                 parent_id;
                 model_id;
                 provider_id;
                 agent;
                 summary = fbool "summary" value;
                 cost;
                 tokens_input;
                 tokens_output;
                 tokens_reasoning;
                 tokens_cache_read;
                 tokens_cache_write;
                 variant = fstring "variant" value;
                 finish = fstring "finish" value;
                 error;
                 time_completed =
                   Option.bind time (nonneg_int "completed");
               })
      | _ -> None)
  | _ -> None

let valid_part value =
  let metadata_ok =
    match field "metadata" value with
    | None -> true
    | Some (Json.Object _) -> true
    | Some _ -> false
  in
  match fstring "type" value with
  | Some "text" -> fstring "text" value <> None && metadata_ok
  | Some "reasoning" ->
      fstring "text" value <> None && metadata_ok
      && Option.bind (field "time" value) (nonneg_int "start") <> None
  | Some "file" ->
      fstring "mime" value <> None && fstring "url" value <> None
  | Some "agent" -> fstring "name" value <> None
  | Some "compaction" -> fbool "auto" value <> None
  | Some "subtask" ->
      fstring "prompt" value <> None
      && fstring "description" value <> None
      && fstring "agent" value <> None
  | Some "retry" ->
      nonneg_int "attempt" value <> None
      && Option.bind (field "error" value) decode_error <> None
      && Option.bind (field "time" value) (nonneg_int "created") <> None
  | Some "step-start" -> true
  | Some "step-finish" ->
      fstring "reason" value <> None
      && ffloat "cost" value <> None
      && Option.bind (field "tokens" value) (ffloat "input") <> None
      && Option.bind (field "tokens" value) (ffloat "output") <> None
      && Option.bind (field "tokens" value) (ffloat "reasoning") <> None
      && Option.bind
           (Option.bind (field "tokens" value) (field "cache"))
           (ffloat "read")
         <> None
      && Option.bind
           (Option.bind (field "tokens" value) (field "cache"))
           (ffloat "write")
         <> None
  | Some "snapshot" -> fstring "snapshot" value <> None
  | Some "patch" ->
      fstring "hash" value <> None
      &&
      (match field "files" value with
       | Some (Json.Array files) ->
           List.for_all (fun f -> Json.as_string f <> None) files
       | _ -> false)
  | Some "tool" -> (
      let state = field "state" value in
      let input_ok =
        match Option.bind state (field "input") with
        | Some (Json.Object _) -> true
        | _ -> false
      in
      fstring "callID" value <> None
      && fstring "tool" value <> None
      && metadata_ok && input_ok
      &&
      match Option.bind state (fstring "status") with
      | Some "pending" -> Option.bind state (fstring "raw") <> None
      | Some "running" ->
          Option.bind
            (Option.bind state (field "time"))
            (nonneg_int "start")
          <> None
      | Some "completed" ->
          Option.bind state (fstring "output") <> None
          && Option.bind state (fstring "title") <> None
          && (match Option.bind state (field "metadata") with
              | Some (Json.Object _) -> true
              | _ -> false)
          && Option.bind
               (Option.bind state (field "time"))
               (nonneg_int "start")
             <> None
          && Option.bind
               (Option.bind state (field "time"))
               (nonneg_int "end")
             <> None
      | Some "error" ->
          Option.bind state (fstring "error") <> None
          && Option.bind
               (Option.bind state (field "time"))
               (nonneg_int "start")
             <> None
          && Option.bind
               (Option.bind state (field "time"))
               (nonneg_int "end")
             <> None
      | _ -> false)
  | _ -> false

(* --- projection helpers --- *)

let synthetic_id source used =
  let prefix =
    String.sub source 0 (min 16 (String.length source))
  in
  let alphabet =
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
  in
  let rec attempt salt =
    let hex =
      Provider_bedrock.sha256_hex
        ("v1-synthetic:" ^ source
        ^ if salt = 0 then "" else ":" ^ string_of_int salt)
    in
    (* BigInt(hex) in base 62, least significant digit first,
       padded on the left with alphabet[0] to 14 digits. *)
    let digits =
      Array.init (String.length hex) (fun i ->
          let c = hex.[i] in
          if c >= '0' && c <= '9' then Char.code c - Char.code '0'
          else Char.code c - Char.code 'a' + 10)
    in
    let suffix = Buffer.create 14 in
    let value = ref digits in
    while Buffer.length suffix < 14 do
      let remainder = ref 0 in
      let quotient = Array.make (Array.length !value) 0 in
      Array.iteri
        (fun i digit ->
          let current = (!remainder * 16) + digit in
          quotient.(i) <- current / 62;
          remainder := current mod 62)
        !value;
      Buffer.add_char suffix alphabet.[!remainder];
      value := quotient
    done;
    let reversed =
      let text = Buffer.contents suffix in
      String.init (String.length text) (fun i ->
          text.[String.length text - 1 - i])
    in
    let id = prefix ^ reversed in
    if List.mem id !used then attempt (salt + 1)
    else begin
      used := id :: !used;
      id
    end
  in
  attempt 0

let percent_decode text =
  let buf = Buffer.create (String.length text) in
  let hex c =
    if c >= '0' && c <= '9' then Some (Char.code c - Char.code '0')
    else if c >= 'a' && c <= 'f' then Some (Char.code c - Char.code 'a' + 10)
    else if c >= 'A' && c <= 'F' then Some (Char.code c - Char.code 'A' + 10)
    else None
  in
  let rec loop i =
    if i < String.length text then
      if
        text.[i] = '%' && i + 2 < String.length text
        && hex text.[i + 1] <> None && hex text.[i + 2] <> None
      then begin
        Buffer.add_char buf
          (Char.chr
             ((Option.get (hex text.[i + 1]) * 16)
             + Option.get (hex text.[i + 2])));
        loop (i + 3)
      end
      else begin
        Buffer.add_char buf text.[i];
        loop (i + 1)
      end
  in
  loop 0;
  Buffer.contents buf

let migrate_file part =
  let url = Option.value (fstring "url" part) ~default:"" in
  if not (starts_with "data:" url) then []
  else
    match String.index_opt url ',' with
    | None -> []
    | Some comma ->
        let header = String.sub url 0 comma in
        let payload =
          String.sub url (comma + 1) (String.length url - comma - 1)
        in
        let data =
          if
            String.length header >= 7
            && String.sub header (String.length header - 7) 7 = ";base64"
          then
            (* Buffer.from(payload, "base64").toString("base64") *)
            match Provider_bedrock.base64_decode payload with
            | Some raw -> Provider_bedrock.base64_encode raw
            | None -> Provider_bedrock.base64_encode payload
          else Provider_bedrock.base64_encode (percent_decode payload)
        in
        let source = field "source" part in
        let source_json =
          match
            ( Option.bind source (fstring "type"),
              Option.bind source (fstring "uri") )
          with
          | Some "resource", Some uri ->
              Json.Object
                [ ("type", Json.String "uri"); ("uri", Json.String uri) ]
          | _ -> Json.Object [ ("type", Json.String "inline") ]
        in
        let mention =
          match Option.bind source (field "text") with
          | Some text ->
              (match
                 ( fstring "value" text,
                   ffloat "start" text,
                   ffloat "end" text )
               with
               | Some value, Some start, Some end_ ->
                   [
                     ( "mention",
                       Json.Object
                         [
                           ("text", Json.String value);
                           ("start", json_float start);
                           ("end", json_float end_);
                         ] );
                   ]
               | _ -> [])
          | None -> []
        in
        [
          Json.Object
            ([
               ("data", Json.String data);
               ( "mime",
                 Json.String (Option.value (fstring "mime" part) ~default:"")
               );
               ("source", source_json);
             ]
             @ opt_field "name" (fun s -> Json.String s)
                 (fstring "filename" part)
             @ mention);
        ]

let unavailable_file part =
  let label =
    match fstring "filename" part with
    | Some filename -> filename
    | None -> (
        let source = field "source" part in
        match
          ( Option.bind source (fstring "type"),
            Option.bind source (fstring "uri") )
        with
        | Some "resource", Some uri -> uri
        | _ -> Option.value (fstring "url" part) ~default:"")
  in
  Printf.sprintf "[Attachment unavailable after migration: %s (%s)]" label
    (Option.value (fstring "mime" part) ~default:"")

let migrate_error error =
  let name = Option.value (fstring "name" error) ~default:"" in
  let data = Option.value (field "data" error) ~default:Json.Null in
  let message =
    match fstring "message" data with
    | Some message -> message
    | None ->
        if name = "MessageOutputLengthError" then
          "The model exceeded its output limit"
        else name
  in
  let type_ =
    match name with
    | "ProviderAuthError" -> "provider.auth"
    | "ContentFilterError" -> "provider.content-filter"
    | "ContextOverflowError" -> "provider.invalid-request"
    | "StructuredOutputError" | "MessageOutputLengthError" ->
        "provider.invalid-output"
    | "MessageAbortedError" -> "aborted"
    | "APIError" -> "provider.error"
    | _ -> "unknown"
  in
  Json.Object
    [ ("type", Json.String type_); ("message", Json.String message) ]

let normalize_finish = function
  | None -> None
  | Some finish ->
      if
        List.mem finish
          [ "stop"; "length"; "tool-calls"; "content-filter"; "error"; "unknown" ]
      then Some finish
      else Some "unknown"

let migrate_tool part fallback =
  let state = Option.value (field "state" part) ~default:Json.Null in
  let status = Option.value (fstring "status" state) ~default:"" in
  let input = Option.value (field "input" state) ~default:Json.Null in
  let base =
    [
      ("type", Json.String "tool");
      ("id", Json.String (Option.value (fstring "callID" part) ~default:""));
      ("name", Json.String (Option.value (fstring "tool" part) ~default:""));
    ]
    @ opt_field "native" Fun.id (field "metadata" part)
  in
  let time = field "time" state in
  let start = Option.bind time (nonneg_int "start") in
  let end_ = Option.bind time (nonneg_int "end") in
  match status with
  | "completed" ->
      let content =
        if Option.bind time (nonneg_int "compacted") = None then
          Json.Object
            [
              ("type", Json.String "text");
              ( "text",
                Json.String
                  (Option.value (fstring "output" state) ~default:"") );
            ]
          :: (match field "attachments" state with
              | Some (Json.Array files) ->
                  List.map
                    (fun file ->
                      Json.Object
                        ([
                           ("type", Json.String "file");
                           ( "uri",
                             Json.String
                               (Option.value (fstring "url" file) ~default:"")
                           );
                           ( "mime",
                             Json.String
                               (Option.value (fstring "mime" file) ~default:"")
                           );
                         ]
                         @ opt_field "name" (fun s -> Json.String s)
                             (fstring "filename" file)))
                    files
              | _ -> [])
        else
          [
            Json.Object
              [
                ("type", Json.String "text");
                ("text", Json.String "[Old tool result content cleared]");
              ];
          ]
      in
      Json.Object
        (base
         @ [
             ( "state",
               Json.Object
                 [
                   ("status", Json.String "completed");
                   ("input", input);
                   ("content", Json.Array content);
                   ( "metadata",
                     Option.value (field "metadata" state) ~default:Json.Null
                   );
                 ] );
             ( "time",
               Json.Object
                 [
                   ("created", json_int (Option.value start ~default:0));
                   ("completed", json_int (Option.value end_ ~default:0));
                 ] );
           ])
  | "error" ->
      let metadata = field "metadata" state in
      let content =
        match Option.bind metadata (fstring "output") with
        | Some output ->
            [
              ( "content",
                Json.Array
                  [
                    Json.Object
                      [
                        ("type", Json.String "text");
                        ("text", Json.String output);
                      ];
                  ] );
            ]
        | None -> []
      in
      Json.Object
        (base
         @ [
             ( "state",
               Json.Object
                 ([
                    ("status", Json.String "error");
                    ("input", input);
                    ( "error",
                      Json.Object
                        [
                          ("type", Json.String "tool.execution");
                          ( "message",
                            Json.String
                              (Option.value (fstring "error" state)
                                 ~default:"") );
                        ] );
                  ]
                  @ content
                  @ opt_field "metadata" Fun.id metadata) );
             ( "time",
               Json.Object
                 [
                   ("created", json_int (Option.value start ~default:0));
                   ("completed", json_int (Option.value end_ ~default:0));
                 ] );
           ])
  | _ ->
      let metadata =
        if status = "running" then field "metadata" state else None
      in
      Json.Object
        (base
         @ [
             ( "state",
               Json.Object
                 ([
                    ("status", Json.String "error");
                    ("input", input);
                    ( "error",
                      Json.Object
                        [
                          ("type", Json.String "tool.interrupted");
                          ( "message",
                            Json.String
                              "Tool execution was interrupted before V2 \
                               migration" );
                        ] );
                  ]
                  @ opt_field "metadata" Fun.id metadata) );
             ( "time",
               Json.Object
                 [
                   ( "created",
                     json_int
                       (if status = "running" then
                          Option.value start ~default:fallback
                        else fallback) );
                 ] );
           ])

let renamed_tools = [ ("bash", "shell"); ("task", "subagent"); ("apply_patch", "patch") ]
let path_tools = [ "read"; "edit"; "write" ]
let removed_tools = [ "todowrite" ]

let legacy_tool_notice (messages : projected list) =
  let start =
    List.fold_left
      (fun acc (index, message) ->
        if message.type_ = "compaction" then index else acc)
      (-1)
      (List.mapi (fun i m -> (i, m)) messages)
  in
  let called =
    List.concat_map
      (fun (index, (message : projected)) ->
        if index <= start || message.type_ <> "assistant" then []
        else
          match field "content" message.data with
          | Some (Json.Array items) ->
              List.filter_map
                (fun item ->
                  if fstring "type" item = Some "tool" then
                    fstring "name" item
                  else None)
                items
          | _ -> [])
      (List.mapi (fun i m -> (i, m)) messages)
  in
  let has name = List.mem name called in
  let list names =
    String.concat ", " (List.map (fun name -> "`" ^ name ^ "`") names)
  in
  let renamed = List.filter (fun (name, _) -> has name) renamed_tools in
  let paths = List.filter has path_tools in
  let removed = List.filter has removed_tools in
  let parts =
    (match renamed with
     | [ (name, next) ] ->
         [
           Printf.sprintf "The `%s` tool is now `%s` and must be called by \
                           that name."
             name next;
         ]
     | [] -> []
     | _ ->
         [
           "The following tools were renamed and must be called by their \
            new names: "
           ^ String.concat "; "
               (List.map
                  (fun (name, next) ->
                    Printf.sprintf "`%s` is now `%s`" name next)
                  renamed)
           ^ ".";
         ])
    @ (if has "task" then
         [
           "The `subagent` tool takes `agent` instead of `subagent_type` \
            and `sessionID` instead of `task_id`.";
         ]
       else [])
    @ (match paths with
       | [ name ] ->
           [
             Printf.sprintf
               "The `%s` tool now takes `path` instead of `filePath`." name;
           ]
       | [] -> []
       | _ ->
           [
             Printf.sprintf
               "The following tools now take `path` instead of `filePath`: \
                %s."
               (list paths);
           ])
    @ (if has "skill" then
         [ "The `skill` tool now takes `id` instead of `name`." ]
       else [])
    @ (match removed with
       | [ name ] ->
           [
             Printf.sprintf
               "The `%s` tool is no longer available by default. Only call \
                it if it is in your tool list."
               name;
           ]
       | [] -> []
       | _ ->
           [
             Printf.sprintf
               "The following tools are no longer available by default. \
                Only call them if they are in your tool list: %s."
               (list removed);
           ])
  in
  if parts = [] then None
  else Some (String.concat "\n\n" ("The available tools have changed." :: parts))

(* --- transformSession --- *)

type session_row = {
  id : string;
  agent : string option;
  model : Json.t option;
}

let transform_session ~session ~(messages : source_message list)
    ~(parts : source_part list) =
  let warnings = ref [] in
  let warn warning = warnings := !warnings @ [ warning ] in
  let decoded_messages =
    List.filter_map
      (fun (row : source_message) ->
        let value =
          match Json.parse row.data with
          | Ok (Json.Object _ as value) -> decode_message value
          | _ -> None
        in
        match value with
        | Some value -> Some (row, value)
        | None ->
            warn
              {
                reason = "invalid-message";
                session_id = session.id;
                message_id = Some row.id;
                part_id = None;
                observed_type = None;
              };
            None)
      messages
    |> List.sort (fun ((a : source_message), _) ((b : source_message), _) ->
           match compare a.time_created b.time_created with
           | 0 -> String.compare a.id b.id
           | n -> n)
  in
  let message_ids = List.map (fun (row : source_message) -> row.id) messages in
  let decoded_parts =
    List.filter_map
      (fun (row : source_part) ->
        let parsed =
          match Json.parse row.part_data with
          | Ok value -> Some value
          | Error _ -> None
        in
        let observed_type =
          Option.bind parsed (fun value ->
              Option.map
                (function
                  | Json.String text -> text
                  | Json.Number text -> text
                  | Json.Bool b -> string_of_bool b
                  | Json.Null -> "null"
                  | Json.Array _ -> "[object Object]"
                  | Json.Object _ -> "[object Object]")
                (field "type" value))
        in
        if not (List.mem row.message_id message_ids) then begin
          warn
            {
              reason = "orphan-part";
              session_id = session.id;
              message_id = Some row.message_id;
              part_id = Some row.part_id;
              observed_type;
            };
          None
        end
        else
          match parsed with
          | Some (Json.Object _ as value) when valid_part value ->
              Some (row, value)
          | _ ->
              warn
                {
                  reason = "invalid-part";
                  session_id = session.id;
                  message_id = Some row.message_id;
                  part_id = Some row.part_id;
                  observed_type;
                };
              None)
      parts
    |> List.sort (fun ((a : source_part), _) ((b : source_part), _) ->
           String.compare a.part_id b.part_id)
  in
  let parts_of message_id =
    List.filter_map
      (fun ((row : source_part), value) ->
        if row.message_id = message_id then Some value else None)
      decoded_parts
  in
  let paired = ref [] in
  let used = ref (List.map (fun ((row : source_message), _) -> row.id) decoded_messages) in
  let row_of (source : source_message) ~id ~type_ ~time_updated data =
    {
      id;
      session_id = source.session_id;
      type_;
      seq = 0;
      time_created = source.time_created;
      time_updated;
      data;
    }
  in
  let serialize_recent tail =
    String.concat "\n\n"
      (List.concat_map
         (fun ((row : source_message), value) ->
           let owned = parts_of row.id in
           match value with
           | User _ ->
               [
                 "[User]: "
                 ^ String.concat "\n\n"
                     (List.filter_map
                        (fun part ->
                          if
                            fstring "type" part = Some "text"
                            && fbool "ignored" part <> Some true
                          then fstring "text" part
                          else None)
                        owned);
               ]
           | Assistant _ ->
               List.filter_map
                 (fun part ->
                   match fstring "type" part with
                   | Some "text" ->
                       Option.map
                         (fun text -> "[Assistant]: " ^ text)
                         (fstring "text" part)
                   | Some "reasoning" -> (
                       match fstring "text" part with
                       | Some text when text <> "" ->
                           Some ("[Assistant reasoning]: " ^ text)
                       | _ -> None)
                   | _ -> None)
                 owned)
         tail)
  in
  let project ((row : source_message), value) =
    if List.mem row.id !paired then []
    else
      let owned = parts_of row.id in
      let part_type part = fstring "type" part in
      match value with
      | User _ -> (
          match
            List.find_opt (fun part -> part_type part = Some "compaction") owned
          with
          | Some compaction -> (
              let paired_summary =
                List.find_opt
                  (fun ((_candidate : source_message), value) ->
                    match value with
                    | Assistant assistant ->
                        assistant.parent_id = row.id
                        && assistant.summary = Some true
                    | User _ -> false)
                  decoded_messages
              in
              match paired_summary with
              | None -> []
              | Some ((summary_row : source_message), Assistant summary) ->
                  paired := summary_row.id :: !paired;
                  if summary.error <> None || summary.time_completed = None
                  then []
                  else
                    let summary_text =
                      String.concat "\n\n"
                        (List.filter_map
                           (fun part ->
                             if part_type part = Some "text" then
                               match fstring "text" part with
                               | Some text when text <> "" -> Some text
                               | _ -> None
                             else None)
                           (parts_of summary_row.id))
                    in
                    let index_of id =
                      let rec loop index = function
                        | [] -> -1
                        | ((candidate : source_message), _) :: rest ->
                            if candidate.id = id then index
                            else loop (index + 1) rest
                      in
                      loop 0 decoded_messages
                    in
                    let tail =
                      match fstring "tail_start_id" compaction with
                      | None -> []
                      | Some tail_id ->
                          let tail_index = index_of tail_id in
                          let compaction_index = index_of row.id in
                          if tail_index < 0 then []
                          else
                            List.filteri
                              (fun index _ ->
                                index >= tail_index
                                && index < compaction_index)
                              decoded_messages
                    in
                    let recent = serialize_recent tail in
                    [
                      row_of row ~id:row.id ~type_:"compaction"
                        ~time_updated:
                          (max row.time_updated summary_row.time_updated)
                        (Json.Object
                           ([
                              ("status", Json.String "completed");
                              ( "reason",
                                Json.String
                                  (if fbool "auto" compaction = Some true
                                   then "auto"
                                   else "manual") );
                              ("summary", Json.String summary_text);
                            ]
                            @ (if recent <> "" then
                                 [
                                   ( "metadata",
                                     Json.Object
                                       [ ("recent", Json.String recent) ] );
                                 ]
                               else [])
                            @ [
                                ( "time",
                                  Json.Object
                                    [
                                      ( "created",
                                        json_int row.time_created );
                                    ] );
                              ]));
                    ]
              | Some (_, User _) -> [])
          | None ->
              let subtasks =
                List.filter (fun part -> part_type part = Some "subtask") owned
              in
              let visible =
                List.filter
                  (fun part ->
                    part_type part = Some "text"
                    && fbool "ignored" part <> Some true)
                  owned
              in
              let files =
                List.filter (fun part -> part_type part = Some "file") owned
              in
              let agents =
                List.filter (fun part -> part_type part = Some "agent") owned
              in
              if
                subtasks <> [] && visible = [] && files = [] && agents = []
              then []
              else
                let ordinary =
                  List.filter
                    (fun part -> fbool "synthetic" part <> Some true)
                    visible
                in
                let synthetic =
                  List.filter
                    (fun part -> fbool "synthetic" part = Some true)
                    visible
                in
                let attachments = List.concat_map migrate_file files in
                let unavailable =
                  List.filter_map
                    (fun part ->
                      let url =
                        Option.value (fstring "url" part) ~default:""
                      in
                      if starts_with "data:" url then None
                      else Some (unavailable_file part))
                    files
                in
                let text =
                  String.concat "\n\n"
                    (List.filter_map
                       (fun part ->
                         if
                           part_type part = Some "text"
                           && fbool "ignored" part <> Some true
                           && fbool "synthetic" part <> Some true
                         then fstring "text" part
                         else if
                           part_type part = Some "file"
                           && not
                                (starts_with "data:"
                                   (Option.value (fstring "url" part)
                                      ~default:""))
                         then Some (unavailable_file part)
                         else None)
                       owned)
                in
                let agent_attachments =
                  List.map
                    (fun part ->
                      Json.Object
                        ([
                           ( "name",
                             Json.String
                               (Option.value (fstring "name" part)
                                  ~default:"") );
                         ]
                         @ (match field "source" part with
                            | Some source -> (
                                match
                                  ( fstring "value" source,
                                    fint "start" source,
                                    fint "end" source )
                                with
                                | Some value, Some start, Some end_ ->
                                    [
                                      ( "mention",
                                        Json.Object
                                          [
                                            ("text", Json.String value);
                                            ("start", json_int start);
                                            ("end", json_int end_);
                                          ] );
                                    ]
                                | _ -> [])
                            | None -> [])))
                    agents
                in
                let synthetic_text =
                  String.concat "\n\n"
                    (List.filter_map (fstring "text") synthetic)
                in
                if
                  ordinary = [] && unavailable = [] && synthetic <> []
                  && attachments = [] && agent_attachments = []
                then
                  [
                    row_of row ~id:row.id ~type_:"synthetic"
                      ~time_updated:row.time_updated
                      (Json.Object
                         [
                           ("text", Json.String synthetic_text);
                           ( "time",
                             Json.Object
                               [ ("created", json_int row.time_created) ] );
                         ]);
                  ]
                else
                  let user =
                    row_of row ~id:row.id ~type_:"user"
                      ~time_updated:row.time_updated
                      (Json.Object
                         ([ ("text", Json.String text) ]
                          @ (if attachments <> [] then
                               [ ("files", Json.Array attachments) ]
                             else [])
                          @ (if agent_attachments <> [] then
                               [ ("agents", Json.Array agent_attachments) ]
                             else [])
                          @ [
                              ( "time",
                                Json.Object
                                  [ ("created", json_int row.time_created) ]
                              );
                            ]))
                  in
                  if synthetic = [] then [ user ]
                  else
                    [
                      user;
                      row_of row
                        ~id:(synthetic_id row.id used)
                        ~type_:"synthetic" ~time_updated:row.time_updated
                        (Json.Object
                           [
                             ("text", Json.String synthetic_text);
                             ( "time",
                               Json.Object
                                 [ ("created", json_int row.time_created) ] );
                           ]);
                    ])
      | Assistant assistant ->
          let parent_parts =
            match
              List.find_opt
                (fun ((candidate : source_message), _) ->
                  candidate.id = assistant.parent_id)
                decoded_messages
            with
            | Some ((parent : source_message), _) -> parts_of parent.id
            | None -> []
          in
          if
            List.exists (fun part -> part_type part = Some "subtask") parent_parts
            && List.exists
                 (fun part ->
                   part_type part = Some "tool"
                   && fstring "tool" part = Some "task")
                 owned
          then []
          else
            let content =
              List.filter_map
                (fun part ->
                  match part_type part with
                  | Some "text" ->
                      Some
                        (Json.Object
                           ([
                              ("type", Json.String "text");
                              ( "text",
                                Json.String
                                  (Option.value (fstring "text" part)
                                     ~default:"") );
                            ]
                            @ opt_field "native" Fun.id
                                (field "metadata" part)))
                  | Some "reasoning" ->
                      let time = field "time" part in
                      Some
                        (Json.Object
                           ([
                              ("type", Json.String "reasoning");
                              ( "text",
                                Json.String
                                  (Option.value (fstring "text" part)
                                     ~default:"") );
                            ]
                            @ opt_field "native" Fun.id
                                (field "metadata" part)
                            @ [
                                ( "time",
                                  Json.Object
                                    ([
                                       ( "created",
                                         json_int
                                           (Option.value
                                              (Option.bind time
                                                 (nonneg_int "start"))
                                              ~default:0) );
                                     ]
                                     @ opt_field "completed" json_int
                                         (Option.bind time
                                            (nonneg_int "end"))) );
                              ]))
                  | Some "tool" ->
                      Some (migrate_tool part row.time_created)
                  | _ -> None)
                owned
            in
            let first_snapshot types =
              List.find_map
                (fun part ->
                  if List.mem (part_type part) (List.map Option.some types)
                  then
                    match part_type part with
                    | Some "patch" -> fstring "hash" part
                    | _ -> fstring "snapshot" part
                  else None)
                owned
            in
            let start =
              match first_snapshot [ "step-start" ] with
              | Some _ as value -> value
              | None -> (
                  match first_snapshot [ "snapshot" ] with
                  | Some _ as value -> value
                  | None -> first_snapshot [ "patch" ])
            in
            let end_ =
              List.fold_left
                (fun acc part ->
                  if part_type part = Some "step-finish" then
                    match fstring "snapshot" part with
                    | Some _ as value -> value
                    | None -> acc
                  else acc)
                None owned
            in
            let snapshot_files =
              List.fold_left
                (fun acc part ->
                  if part_type part = Some "patch" then
                    match field "files" part with
                    | Some (Json.Array files) ->
                        List.fold_left
                          (fun acc file ->
                            match Json.as_string file with
                            | Some name when not (List.mem name acc) ->
                                acc @ [ name ]
                            | _ -> acc)
                          acc files
                    | _ -> acc
                  else acc)
                [] owned
            in
            let finish = normalize_finish assistant.finish in
            [
              row_of row ~id:row.id ~type_:"assistant"
                ~time_updated:row.time_updated
                (Json.Object
                   ([
                      ("agent", Json.String assistant.agent);
                      ( "model",
                        Json.Object
                          [
                            ("providerID", Json.String assistant.provider_id);
                            ("id", Json.String assistant.model_id);
                            ( "variant",
                              Json.String
                                (Option.value assistant.variant
                                   ~default:"default") );
                          ] );
                      ("content", Json.Array content);
                    ]
                    @ (if start <> None || end_ <> None || snapshot_files <> []
                       then
                         [
                           ( "snapshot",
                             Json.Object
                               (opt_field "start"
                                  (fun s -> Json.String s)
                                  start
                                @ opt_field "end" (fun s -> Json.String s) end_
                                @ (if snapshot_files <> [] then
                                     [
                                       ( "files",
                                         Json.Array
                                           (List.map
                                              (fun s -> Json.String s)
                                              snapshot_files) );
                                     ]
                                   else [])) );
                         ]
                       else [])
                    @ opt_field "finish" (fun s -> Json.String s) finish
                    @ [
                        ("cost", json_float assistant.cost);
                        ( "tokens",
                          Json.Object
                            [
                              ("input", json_float assistant.tokens_input);
                              ("output", json_float assistant.tokens_output);
                              ( "reasoning",
                                json_float assistant.tokens_reasoning );
                              ( "cache",
                                Json.Object
                                  [
                                    ( "read",
                                      json_float
                                        assistant.tokens_cache_read );
                                    ( "write",
                                      json_float
                                        assistant.tokens_cache_write );
                                  ] );
                            ] );
                      ]
                    @ opt_field "error" migrate_error assistant.error
                    @ [
                        ( "time",
                          Json.Object
                            ([ ("created", json_int row.time_created) ]
                             @ (if assistant.time_completed <> None then
                                  [ ("completed", json_int row.time_updated) ]
                                else [])) );
                      ]));
            ]
  in
  let projected =
    List.concat_map project decoded_messages
    |> List.mapi (fun seq message -> { message with seq })
  in
  let migrated =
    match List.rev projected with
    | [] -> projected
    | last :: _ -> (
        match legacy_tool_notice projected with
        | None -> projected
        | Some notice ->
            projected
            @ [
                {
                  last with
                  id = synthetic_id last.id used;
                  type_ = "system";
                  seq = List.length projected;
                  data =
                    Json.Object
                      [
                        ("text", Json.String notice);
                        ( "time",
                          Json.Object
                            [ ("created", json_int last.time_created) ] );
                      ];
                };
              ])
  in
  let assistants =
    List.filter_map
      (fun (_, value) ->
        match value with Assistant assistant -> Some assistant | User _ -> None)
      decoded_messages
  in
  let latest_user =
    List.fold_left
      (fun acc ((row : source_message), value) ->
        match value with
        | User user ->
            let owned = parts_of row.id in
            if
              List.exists
                (fun part -> fstring "type" part = Some "compaction")
                owned
            then acc
            else if
              (not
                 (List.exists
                    (fun part -> fstring "type" part = Some "subtask")
                    owned))
              || not
                   (List.for_all
                      (fun part -> fstring "type" part = Some "subtask")
                      owned)
            then Some user
            else acc
        | Assistant _ -> acc)
      None decoded_messages
  in
  let sum f = List.fold_left (fun total a -> total +. f a) 0. assistants in
  {
    messages = migrated;
    session =
      {
        agent =
          (match session.agent with
           | Some _ as agent -> agent
           | None -> Option.map (fun (user : user_info) -> user.agent) latest_user);
        model =
          (match session.model with
           | Some _ as model -> model
           | None ->
               Option.map
                 (fun (user : user_info) ->
                   Json.Object
                     [
                       ("id", Json.String user.model_id);
                       ("providerID", Json.String user.model_provider);
                       ( "variant",
                         Json.String
                           (Option.value user.model_variant
                              ~default:"default") );
                     ])
                 latest_user);
        cost = sum (fun a -> a.cost);
        tokens_input = sum (fun a -> a.tokens_input);
        tokens_output = sum (fun a -> a.tokens_output);
        tokens_reasoning = sum (fun a -> a.tokens_reasoning);
        tokens_cache_read = sum (fun a -> a.tokens_cache_read);
        tokens_cache_write = sum (fun a -> a.tokens_cache_write);
      };
    watermark = List.length migrated - 1;
    warnings = !warnings;
  }

(* --- status / run over the database --- *)

type migration_state = Sessions of string option | Completed_state

let runtime_state : [ `Idle | `Running of progress | `Error of string ] ref =
  ref `Idle

let update_progress progress =
  match !runtime_state with
  | `Running _ -> runtime_state := `Running progress
  | _ -> ()

let ( let* ) = Result.bind

let exec db script =
  let* _ = Sqlite_store.exec db script in
  Ok ()

let query db columns rest = Sqlite_store.query db columns rest
let query_one db columns rest = Sqlite_store.query_one db columns rest

(* --- duck target writes (phase 20) --- *)

let duck_enabled () = Duck_backend.enabled ()

(* Phase 121: classified twins throughout V1_migration.
   The plain forms swallow a corrupt segment as absent:
   read_state read the completed state as None, so a startup
   run re-executed the whole migration over live data (event
   clear, duplicate state row, session loop never advancing
   because the cursor write never landed), and the
   insert-ignore probes blind-wrote over existing
   session/message rows.  Storage failures now return Error
   (Sqlite_error classified message, verbatim) plus a stderr
   classified-failure line and writes refuse with zero
   writes; caller-shape refusals (Other_error) keep the
   historical silent Error with the message verbatim. *)
let report_failure label (e : Duck_db.classified_error) =
  if e.Duck_db.kind <> Duck_db.Other_error then
    Printf.eprintf "v1_migration duck backend: %s failed: %s\n%!"
      label e.Duck_db.message

let with_duck label (db : Sqlite_store.t)
    (f : Duck_db.db -> ('a, Duck_db.classified_error) result) :
    ('a, Sqlite_store.error) result =
  Duck_backend.with_duck "v1_migration" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      if state.Duck_backend.broken <> None then
        Result.Error (Sqlite_store.Sqlite_error "v1_migration duck backend broken")
      else
        match f state.Duck_backend.duck with
        | Ok value ->
            Duck_backend.persist "v1_migration" state;
            Ok value
        | Error e ->
            report_failure label e;
            Result.Error (Sqlite_store.Sqlite_error e.Duck_db.message))

let duck_read label (db : Sqlite_store.t)
    (f : Duck_db.db -> ('a, Duck_db.classified_error) result) :
    ('a, Sqlite_store.error) result =
  Duck_backend.with_duck "v1_migration" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      if state.Duck_backend.broken <> None then
        Result.Error (Sqlite_store.Sqlite_error "v1_migration duck backend broken")
      else
        match f state.Duck_backend.duck with
        | Ok value -> Ok value
        | Error e ->
            report_failure label e;
            Result.Error (Sqlite_store.Sqlite_error e.Duck_db.message))

(* One session_v2 duck row (37 cells, Duck_db.session_v2_columns
   order) from a name -> text-option association, as read from a
   sqlite source row.  Integer columns become Int cells, [cost]
   stays Text (the duck encoding of the real column), missing
   columns are Null except [resume_attempts] (schema default 0). *)
let session_v2_int_columns =
  [
    "summary_additions"; "summary_deletions"; "summary_files";
    "tokens_input"; "tokens_output"; "tokens_reasoning";
    "tokens_cache_read"; "tokens_cache_write"; "time_created";
    "time_updated"; "time_busy"; "time_idle"; "time_viewed";
    "time_compacting"; "time_archived"; "time_suspended";
    "resume_attempts";
  ]

let session_v2_cells values =
  List.map
    (fun column ->
      match List.assoc_opt column values with
      | Some (Some text) ->
          if List.mem column session_v2_int_columns then
            match Int64.of_string_opt text with
            | Some n -> Duck_db.Int n
            | None -> Duck_db.Text text
          else Duck_db.Text text
      | _ ->
          if column = "resume_attempts" then Duck_db.Int 0L
          else Duck_db.Null)
    Duck_db.session_v2_columns

let duck_session_exists db session_id =
  duck_read "session exists" db (fun duck ->
      Duck_db.session_v2_exists_classified duck session_id)

(* Insert-or-ignore one session_v2 row; true when this call
   inserted it. *)
let duck_session_insert_ignore db values =
  with_duck "session insert-ignore" db (fun duck ->
      let insert () =
        Result.map
          (fun () -> true)
          (Duck_db.session_v2_upsert_classified duck
             (session_v2_cells values))
      in
      match List.assoc_opt "id" values with
      | Some (Some id) ->
          Result.bind
            (Duck_db.session_v2_exists_classified duck id)
            (fun present -> if present then Ok false else insert ())
      | _ -> insert ())

let duck_message_insert_ignore db (row : Duck_db.session_message_row) =
  with_duck "message insert-ignore" db (fun duck ->
      Result.bind
        (Duck_db.session_message_get_classified duck row.sm_id)
        (fun existing ->
          if existing <> None then Ok ()
          else Duck_db.session_message_insert_classified duck row))

(* --- native foreign-source reader (phase 173) ---

   Delete-sqlite-fallback third cut: the v1 legacy source
   (under duck) and the opencode-next.db source used to be
   read through a spawned sqlite3 child.  Both are foreign
   read-only sources, so they now load through the native
   [Sqlite_file] reader (WAL replay included) into a
   rendered snapshot: schema (names/columns) for every
   table, text rows only for the tables the migration
   reads.  Values render as the old CAST(... AS TEXT)
   projection did (NULL stays None).  Snapshots cache by
   path + size/mtime of file and -wal; the source files
   are not written by the migration, so a stamp hit is
   the same source.  The explicit-sqlite main path keeps
   its SQL reads (source and target are the same store
   there); the next source is native under both backends. *)

type source_snapshot = {
  snap_tables : (string * string list) list;
  snap_rows : (string, string option list list) Hashtbl.t;
}

let source_needed_main =
  [ "project"; "session"; "message"; "part"; "migration_v1_api_message" ]

let source_needed_next = [ "project"; "session"; "session_message" ]

let render_source_value = function
  | Sqlite_file.Null -> None
  | Sqlite_file.Int n -> Some (Int64.to_string n)
  | Sqlite_file.Text s | Sqlite_file.Blob s -> Some s
  | Sqlite_file.Float f ->
      let text = Printf.sprintf "%.15g" f in
      Some
        (if
           String.contains text '.' || String.contains text 'e'
           || String.contains text 'n'
         then text
         else text ^ ".0")

let cannot_read_source path msg : ('a, Sqlite_store.error) result =
  Error
    (Sqlite_store.Sqlite_error
       (Printf.sprintf "cannot read database: %s (%s)" path msg))

let load_source_snapshot path needed :
    (source_snapshot, Sqlite_store.error) result =
  if
    path = ":memory:" || path = "" || not (Sys.file_exists path)
    || (Unix.stat path).Unix.st_size = 0
  then Ok { snap_tables = []; snap_rows = Hashtbl.create 4 }
  else
    match
      Sqlite_file.with_tables path (fun tables scan ->
          let snap_tables =
            List.map
              (fun ti ->
                (ti.Sqlite_file.ti_name, ti.Sqlite_file.ti_columns))
              tables
          in
          let snap_rows = Hashtbl.create 8 in
          let rec go = function
            | [] -> Ok { snap_tables; snap_rows }
            | name :: rest -> (
                match
                  List.find_opt
                    (fun ti -> ti.Sqlite_file.ti_name = name)
                    tables
                with
                | None -> go rest
                | Some ti -> (
                    match scan ti with
                    | Error msg -> Error msg
                    | Ok rows ->
                        Hashtbl.replace snap_rows name
                          (List.map
                             (fun (_rowid, values) ->
                               List.map render_source_value values)
                             rows);
                        go rest))
          in
          go needed)
    with
    | Ok (Ok snapshot) -> Ok snapshot
    | Ok (Error msg) -> cannot_read_source path msg
    | Error msg -> cannot_read_source path msg

let source_cache :
    (string, (int * float * int * float) * source_snapshot) Hashtbl.t =
  Hashtbl.create 4

let source_stamp path =
  let stamp_of p =
    if Sys.file_exists p then
      let st = Unix.stat p in
      (st.Unix.st_size, st.Unix.st_mtime)
    else (0, 0.)
  in
  let size, mtime = stamp_of path in
  let wal_size, wal_mtime = stamp_of (path ^ "-wal") in
  (size, mtime, wal_size, wal_mtime)

let cached_source_snapshot path needed =
  let stamp = source_stamp path in
  match Hashtbl.find_opt source_cache path with
  | Some (cached_stamp, snapshot) when cached_stamp = stamp ->
      (* a snapshot loaded for the other needed-set may lack
         rows this caller reads; reload then *)
      if
        List.for_all
          (fun name ->
            (not (List.mem_assoc name snapshot.snap_tables))
            || Hashtbl.mem snapshot.snap_rows name)
          needed
      then Ok snapshot
      else
        let* snapshot = load_source_snapshot path needed in
        Hashtbl.replace source_cache path (stamp, snapshot);
        Ok snapshot
  | _ ->
      let* snapshot = load_source_snapshot path needed in
      Hashtbl.replace source_cache path (stamp, snapshot);
      Ok snapshot

let main_source_snapshot (db : Sqlite_store.t) =
  cached_source_snapshot db.Sqlite_store.path source_needed_main

let snap_table_exists snapshot name =
  List.mem_assoc name snapshot.snap_tables

let snap_columns snapshot table =
  Option.value (List.assoc_opt table snapshot.snap_tables) ~default:[]

let snap_rows snapshot table :
    (string option list list, Sqlite_store.error) result =
  if not (snap_table_exists snapshot table) then
    Error (Sqlite_store.Sqlite_error ("no such table: " ^ table))
  else
    Ok
      (Option.value (Hashtbl.find_opt snapshot.snap_rows table)
         ~default:[])

(* Project [columns] out of a snapshot table, in row order;
   a missing column refuses like the old SQL did. *)
let snap_select snapshot table columns :
    (string option list list, Sqlite_store.error) result =
  let available = snap_columns snapshot table in
  match
    List.find_opt (fun column -> not (List.mem column available)) columns
  with
  | Some column ->
      Error (Sqlite_store.Sqlite_error ("no such column: " ^ column))
  | None ->
      let index_of column =
        let rec go i = function
          | [] -> 0
          | c :: _ when c = column -> i
          | _ :: rest -> go (i + 1) rest
        in
        go 0 available
      in
      let indexes = List.map index_of columns in
      let* rows = snap_rows snapshot table in
      Ok
        (List.map
           (fun row ->
             List.map
               (fun i -> Option.join (List.nth_opt row i))
               indexes)
           rows)

let snap_select_where_eq snapshot table columns filter_column value =
  let* rows = snap_select snapshot table (filter_column :: columns) in
  Ok
    (List.filter_map
       (function
         | Some key :: rest when key = value -> Some rest | _ -> None)
       rows)

(* Main-source select: native snapshot under duck, SQL
   under explicit sqlite (same store). *)
let source_select db table columns =
  if duck_enabled () then
    let* snapshot = main_source_snapshot db in
    snap_select snapshot table columns
  else query db columns ("FROM " ^ table)

let source_select_where_eq db table columns filter_column value =
  if duck_enabled () then
    let* snapshot = main_source_snapshot db in
    snap_select_where_eq snapshot table columns filter_column value
  else
    query db columns
      ("FROM " ^ table ^ " WHERE " ^ filter_column ^ " = "
      ^ Sqlite_store.sql_text value)

let table_exists db name =
  if duck_enabled () then
    let* snapshot = main_source_snapshot db in
    Ok (snap_table_exists snapshot name)
  else
    let* row =
      query_one db [ "name" ]
        ("FROM sqlite_master WHERE type = 'table' AND name = "
        ^ Sqlite_store.sql_text name)
    in
    Ok (Option.is_some row)

let has_legacy_sessions db = table_exists db "session"

let parse_state value =
  match value with
  | Json.Object _ -> (
      match fstring "phase" value with
      | Some "completed" -> Some Completed_state
      | Some "sessions" -> (
          match field "cursor" value with
          | None -> Some (Sessions None)
          | Some (Json.String cursor) -> Some (Sessions (Some cursor))
          | Some _ -> None)
      | _ -> None)
  | _ -> None

let read_state db =
  if duck_enabled () then
    (* phase 20: state lives in duck kv; a state left in the
       sqlite source by an earlier sqlite-path run was carried
       over by the phase 19 stock import when it applied *)
    let* text =
      duck_read "read state" db (fun duck ->
          Duck_db.kv_get_classified duck migration_state_key)
    in
    match text with
    | Some text -> (
        match Json.parse text with
        | Ok value -> Ok (parse_state value)
        | Error _ -> Ok None)
    | None -> Ok None
  else
    let* has_kv = table_exists db "kv" in
    if not has_kv then Ok None
    else
      let* row =
        query_one db [ "value" ]
          ("FROM kv WHERE key = " ^ Sqlite_store.sql_text migration_state_key)
      in
      match row with
      | Some [ Some text ] -> (
          match Json.parse text with
          | Ok value -> Ok (parse_state value)
          | Error _ -> Ok None)
      | _ -> Ok None

let write_state db ~now state =
  let value =
    match state with
    | Completed_state -> Json.Object [ ("phase", Json.String "completed") ]
    | Sessions cursor ->
        Json.Object
          ([ ("phase", Json.String "sessions") ]
           @ opt_field "cursor" (fun s -> Json.String s) cursor)
  in
  if duck_enabled () then
    with_duck "write state" db (fun duck ->
        Duck_db.kv_set_classified duck ~now_ms:(Int64.of_int now)
          migration_state_key (Json.to_string value))
  else
    exec db
      (Printf.sprintf
         "INSERT INTO kv (key, value, time_created, time_updated) VALUES (%s, \
          %s, %d, %d) ON CONFLICT(key) DO UPDATE SET value = excluded.value, \
          time_updated = excluded.time_updated;"
         (Sqlite_store.sql_text migration_state_key)
         (Sqlite_store.sql_text (Json.to_string value))
         now now)

let status db =
  let* legacy = has_legacy_sessions db in
  if not legacy then Ok Completed
  else
    let* state = read_state db in
    Ok
      (match !runtime_state with
       | `Running progress -> Running progress
       | `Error error -> Error error
       | `Idle -> (
           match state with
           | Some Completed_state -> Completed
           | _ -> Required))

let int_of_row = function
  | Some [ Some text ] -> int_of_string_opt text
  | _ -> None

let count db rest =
  let* row = query_one db [ "COUNT(*)" ] rest in
  Ok (Option.value (int_of_row row) ~default:0)

(* storedAbsolutePath: posix-absolute or a Windows storage path. *)
let stored_absolute_path input =
  if starts_with "/" input then Some input
  else if
    String.length input >= 3
    && ((input.[0] >= 'A' && input.[0] <= 'Z')
       || (input.[0] >= 'a' && input.[0] <= 'z'))
    && input.[1] = ':'
    && (input.[2] = '/' || input.[2] = '\\')
  then Some input
  else if starts_with "\\\\" input then Some input
  else None

type resolved_directory = {
  project_id : string;
  project_canonical : string;
  project_vcs : string option;
  path : string;
}

type options = {
  data_dir : string;
  next_database_path : string option;
  resolve_directory : string -> resolved_directory option;
  now_ms : unit -> int;
  on_warning : string -> unit;
}

let default_options ~data_dir =
  {
    data_dir;
    next_database_path = None;
    resolve_directory = (fun _ -> None);
    now_ms = (fun () -> int_of_float (Unix.gettimeofday () *. 1000.));
    on_warning = (fun _ -> ());
  }

let next_path options =
  match options.next_database_path with
  | Some _ as path -> path
  | None ->
      if Sys.getenv_opt "OPENCODE_DB" = Some ":memory:" then None
      else Some (Filename.concat options.data_dir "opencode-next.db")

(* --- opencode-next.db import --- *)

type column_strategy = Required | Nullable | Fallback of string

let next_project_columns =
  [
    ("id", Required);
    ("worktree", Required);
    ("vcs", Nullable);
    ("name", Nullable);
    ("icon_url", Nullable);
    ("icon_url_override", Fallback "icon_url");
    ("icon_color", Nullable);
    ("time_created", Required);
    ("time_updated", Required);
    ("time_initialized", Nullable);
    ("sandboxes", Required);
    ("commands", Nullable);
  ]

let next_session_columns =
  [
    ("id", Required);
    ("project_id", Required);
    ("workspace_id", Nullable);
    ("parent_id", Nullable);
    ("fork_session_id", Nullable);
    ("fork_boundary", Nullable);
    ("slug", Required);
    ("directory", Required);
    ("path", Nullable);
    ("title", Nullable);
    ("version", Required);
    ("share_url", Nullable);
    ("summary_additions", Nullable);
    ("summary_deletions", Nullable);
    ("summary_files", Nullable);
    ("summary_diffs", Nullable);
    ("metadata", Nullable);
    ("cost", Required);
    ("tokens_input", Required);
    ("tokens_output", Required);
    ("tokens_reasoning", Required);
    ("tokens_cache_read", Required);
    ("tokens_cache_write", Required);
    ("revert", Nullable);
    ("permission", Nullable);
    ("agent", Nullable);
    ("model", Nullable);
    ("time_created", Required);
    ("time_updated", Required);
    ("time_compacting", Nullable);
    ("time_archived", Nullable);
    ("time_suspended", Nullable);
  ]

let table_columns db table =
  if duck_enabled () then
    let* snapshot = main_source_snapshot db in
    Ok (snap_columns snapshot table)
  else
    let* rows =
      query db [ "name" ]
        ("FROM pragma_table_info(" ^ Sqlite_store.sql_text table ^ ")")
    in
    Ok
      (List.filter_map
         (function [ Some name ] -> Some name | _ -> None)
         rows)

(* Phase 173: next rows come from the native snapshot;
   missing nullable columns project as NULL, a Fallback
   column substitutes its fallback (older next schemas),
   session rows order by id DESC as the SQL did. *)
let select_next_rows snapshot table definition :
    (string option list list, Sqlite_store.error) result =
  let columns = snap_columns snapshot table in
  let missing =
    List.filter_map
      (fun (column, strategy) ->
        if strategy = Required && not (List.mem column columns) then
          Some column
        else None)
      definition
  in
  if missing <> [] then
    Error
      (Sqlite_store.Sqlite_error
         (Printf.sprintf
            "Incompatible opencode-next.db: %s is missing required \
             columns: %s"
            table (String.concat ", " missing)))
  else
    let* rows = snap_rows snapshot table in
    let cell row column =
      let rec go i = function
        | [] -> None
        | c :: _ when c = column -> Option.join (List.nth_opt row i)
        | _ :: rest -> go (i + 1) rest
      in
      go 0 columns
    in
    let projected =
      List.map
        (fun row ->
          List.map
            (fun (column, strategy) ->
              if List.mem column columns then cell row column
              else
                match strategy with
                | Fallback fallback when List.mem fallback columns ->
                    cell row fallback
                | _ -> None)
            definition)
        rows
    in
    Ok
      (if table = "session" then
         List.sort
           (fun a b ->
             compare
               (Option.join (List.nth_opt b 0))
               (Option.join (List.nth_opt a 0)))
           projected
       else projected)

let is_next_database snapshot =
  snap_table_exists snapshot "project"
  && snap_table_exists snapshot "session"
  && snap_table_exists snapshot "session_message"

(* Phase 173: opencode-next.db is a foreign source, not the
   main store -- reading it natively triggers no stock
   import, leaves no .duck file beside it, and spawns no
   sqlite3 child under either backend. *)
let open_next path =
  if not (Sys.file_exists path) then Ok None
  else
    let* snapshot = cached_source_snapshot path source_needed_next in
    Ok (Some snapshot)

let count_next_sessions options =
  match next_path options with
  | None -> Ok 0
  | Some path -> (
      let* opened = open_next path in
      match opened with
      | None -> Ok 0
      | Some source ->
          if not (is_next_database source) then Ok 0
          else
            let* rows = snap_rows source "session" in
            Ok (List.length rows))

let sql_opt = Sqlite_store.sql_text_opt

let upsert_event_sequence db session_id seq ~only_raise =
  Event_sequence.upsert db session_id seq ~only_raise

let import_next_database db options on_progress =
  match next_path options with
  | None -> Ok ()
  | Some path -> (
      let* opened = open_next path in
      match opened with
      | None -> Ok ()
      | Some source ->
              if not (is_next_database source) then begin
                options.on_warning
                  (Printf.sprintf "Skipped incompatible opencode-next.db: %s"
                     path);
                Ok ()
              end
              else
                let* project_rows =
                  select_next_rows source "project" next_project_columns
                in
                let* session_rows =
                  select_next_rows source "session" next_session_columns
                in
                let projects =
                  List.filter_map
                    (fun row ->
                      match row with
                      | Some id :: _ -> Some (id, row)
                      | _ -> None)
                    project_rows
                in
                let rec loop index = function
                  | [] -> Ok ()
                  | row :: rest ->
                      let get name =
                        let rec find i = function
                          | [] -> None
                          | (column, _) :: _ when column = name ->
                              List.nth_opt row i |> Option.join
                          | _ :: tail -> find (i + 1) tail
                        in
                        find 0 next_session_columns
                      in
                      let session_id = Option.value (get "id") ~default:"" in
                      let project_id =
                        Option.value (get "project_id") ~default:""
                      in
                      let project = List.assoc_opt project_id projects in
                      let effective_project =
                        if project = None then global_project_id
                        else project_id
                      in
                      if project = None then
                        options.on_warning
                          (Printf.sprintf
                             "Reassigned previous V2 session with missing \
                              project: %s %s"
                             session_id project_id);
                      let* messages =
                        let* rows =
                          snap_select_where_eq source "session_message"
                            [
                              "id";
                              "session_id";
                              "type";
                              "seq";
                              "time_created";
                              "time_updated";
                              "data";
                            ]
                            "session_id" session_id
                        in
                        Ok
                          (List.sort
                             (fun a b ->
                               let seq row =
                                 Option.value
                                   (Option.bind
                                      (Option.join (List.nth_opt row 3))
                                      int_of_string_opt)
                                   ~default:0
                               in
                               compare (seq a) (seq b))
                             rows)
                      in
                      let* () =
                        if duck_enabled () then Ok () else exec db "BEGIN;"
                      in
                      let finish result =
                        match result with
                        | Ok () ->
                            let* () =
                              if duck_enabled () then Ok ()
                              else exec db "COMMIT;"
                            in
                            on_progress (index + 1);
                            loop (index + 1) rest
                        | Error _ as error ->
                            if not (duck_enabled ()) then
                              ignore (exec db "ROLLBACK;");
                            error
                      in
                      finish
                        (let* () =
                           match project with
                           | None -> Ok ()
                           | Some prow ->
                               let pget name =
                                 let rec find i = function
                                   | [] -> None
                                   | (column, _) :: _
                                     when column = name ->
                                       List.nth_opt prow i |> Option.join
                                   | _ :: tail -> find (i + 1) tail
                                 in
                                 find 0 next_project_columns
                               in
                                Project_store.insert_ignore_full db
                                  ~id:(pget "id") ~worktree:(pget "worktree")
                                  ~vcs:(pget "vcs") ~name:(pget "name")
                                  ~icon_url:(pget "icon_url")
                                  ~icon_url_override:(pget "icon_url_override")
                                  ~icon_color:(pget "icon_color")
                                  ~time_created:(pget "time_created")
                                  ~time_updated:(pget "time_updated")
                                  ~time_initialized:(pget "time_initialized")
                                  ~time_active:(pget "time_updated")
                                  ~sandboxes:(pget "sandboxes")
                                  ~commands:(pget "commands")
                         in
                         let* existing =
                           if duck_enabled () then
                             let* present =
                               duck_session_exists db session_id
                             in
                             Ok (if present then Some [] else None)
                           else
                             query_one db [ "id" ]
                               ("FROM session_v2 WHERE id = "
                               ^ Sqlite_store.sql_text session_id)
                         in
                         if Option.is_some existing then Ok ()
                         else
                           let columns =
                             List.map fst next_session_columns
                           in
                           let* () =
                             if duck_enabled () then
                               let values =
                                 List.map
                                   (fun column ->
                                     ( column,
                                       if column = "project_id" then
                                         Some effective_project
                                       else get column ))
                                   columns
                               in
                               Result.map ignore
                                 (duck_session_insert_ignore db values)
                             else
                               let values =
                                 List.map
                                   (fun column ->
                                     if column = "project_id" then
                                       Sqlite_store.sql_text
                                         effective_project
                                     else sql_opt (get column))
                                   columns
                               in
                               exec db
                                 ("INSERT INTO session_v2 ("
                                 ^ String.concat ", " columns
                                 ^ ") VALUES ("
                                 ^ String.concat ", " values
                                 ^ ");")
                           in
                           let* () =
                             List.fold_left
                               (fun acc message ->
                                 let* () = acc in
                                 match message with
                                 | [
                                     Some id;
                                     Some sid;
                                     Some type_;
                                     Some seq;
                                     Some created;
                                     Some updated;
                                     Some data;
                                   ] ->
                                     if duck_enabled () then
                                       duck_message_insert_ignore db
                                         {
                                           Duck_db.sm_id = id;
                                           sm_session_id = sid;
                                           sm_type = type_;
                                           sm_seq =
                                             Option.value
                                               (int_of_string_opt seq)
                                               ~default:0;
                                           sm_created =
                                             Option.value
                                               (Int64.of_string_opt created)
                                               ~default:0L;
                                           sm_updated =
                                             Option.value
                                               (Int64.of_string_opt updated)
                                               ~default:0L;
                                           sm_data = data;
                                         }
                                     else
                                       exec db
                                         (Printf.sprintf
                                            "INSERT INTO session_message \
                                             (id, session_id, type, seq, \
                                             time_created, time_updated, \
                                             data) VALUES (%s, %s, %s, %s, \
                                             %s, %s, %s);"
                                            (Sqlite_store.sql_text id)
                                            (Sqlite_store.sql_text sid)
                                            (Sqlite_store.sql_text type_)
                                            seq created updated
                                            (Sqlite_store.sql_text data))
                                 | _ -> Ok ())
                               (Ok ()) messages
                           in
                           let last_seq =
                             match List.rev messages with
                             | [ _; _; _; Some seq; _; _; _ ] :: _ ->
                                 Option.value (int_of_string_opt seq)
                                   ~default:(-1)
                             | _ -> -1
                           in
                           upsert_event_sequence db session_id last_seq
                             ~only_raise:false)
                in
                loop 0 session_rows)

(* Duck path only: legacy project rows live in the sqlite
   source, not the duck file, so copy them over (insert-or-
   ignore) before the session loop looks projects up --
   otherwise every legacy session would be reassigned to
   global.  Columns the old schema lacks import as absent. *)
let import_source_projects db =
  let* has_project = table_exists db "project" in
  if not has_project then Ok ()
  else
    let* columns = table_columns db "project" in
    let wanted =
      [
        "id"; "worktree"; "vcs"; "name"; "icon_url";
        "icon_url_override"; "icon_color"; "time_created";
        "time_updated"; "time_initialized"; "time_active";
        "sandboxes"; "commands";
      ]
    in
    let present = List.filter (fun c -> List.mem c columns) wanted in
    if not (List.mem "id" present && List.mem "worktree" present) then
      Ok ()
    else
      let* rows = source_select db "project" present in
      List.fold_left
        (fun acc row ->
          let* () = acc in
          let get name =
            let rec find i = function
              | [] -> None
              | column :: _ when column = name ->
                  List.nth_opt row i |> Option.join
              | _ :: tail -> find (i + 1) tail
            in
            find 0 present
          in
          Project_store.insert_ignore_full db ~id:(get "id")
            ~worktree:(get "worktree") ~vcs:(get "vcs") ~name:(get "name")
            ~icon_url:(get "icon_url")
            ~icon_url_override:(get "icon_url_override")
            ~icon_color:(get "icon_color")
            ~time_created:(get "time_created")
            ~time_updated:(get "time_updated")
            ~time_initialized:(get "time_initialized")
            ~time_active:
              (match get "time_active" with
               | Some _ as active -> active
               | None -> get "time_updated")
            ~sandboxes:(get "sandboxes") ~commands:(get "commands"))
        (Ok ()) rows

(* --- run --- *)

let run db options =
  let* state = read_state db in
  if state = Some Completed_state then Ok Completed
  else
    let* legacy = has_legacy_sessions db in
    if not legacy then Ok Completed
    else
      let now = options.now_ms () in
      let root =
        let dir = options.data_dir in
        if starts_with "/" dir then "/" else Filename.dirname dir
      in
      let* () =
        Project_store.ensure_global db ~id:global_project_id
          ~worktree:root ~now
      in
      let* () =
        if state <> None then Ok ()
        else if duck_enabled () then
          (* clear duck events, then record the cursor; a crash
             between the two just clears again on rerun *)
          let* _ =
            with_duck "clear events" db (fun duck ->
                Duck_db.event_delete_all_classified duck)
          in
          write_state db ~now (Sessions None)
        else
          let* () = exec db "BEGIN;" in
          let rec clear () =
            let* () =
              exec db
                (Printf.sprintf
                   "DELETE FROM event WHERE rowid IN (SELECT rowid FROM \
                    event LIMIT %d);"
                   event_delete_batch_size)
            in
            let* row = query_one db [ "changes()" ] "" in
            let deleted = Option.value (int_of_row row) ~default:0 in
            if deleted < event_delete_batch_size then Ok () else clear ()
          in
          match
            let* () = clear () in
            write_state db ~now (Sessions None)
          with
          | Ok () -> exec db "COMMIT;"
          | Error _ as error ->
              ignore (exec db "ROLLBACK;");
              error
      in
      let* () =
        if duck_enabled () then import_source_projects db else Ok ()
      in
      let* api_messages = table_exists db "migration_v1_api_message" in
      let* source_total = count_next_sessions options in
      let* legacy_total =
        if duck_enabled () then
          let* rows = source_select db "session" [ "id" ] in
          Ok (List.length rows)
        else count db "FROM session"
      in
      let cursor =
        match state with Some (Sessions cursor) -> cursor | _ -> None
      in
      let* migrated =
        match cursor with
        | None -> Ok 0
        | Some cursor ->
            if duck_enabled () then
              let* rows = source_select db "session" [ "id" ] in
              Ok
                (List.length
                   (List.filter
                      (function
                        | [ Some id ] -> id >= cursor | _ -> false)
                      rows))
            else
              count db
                ("FROM session WHERE id >= "
                ^ Sqlite_store.sql_text cursor)
      in
      let denominator = source_total + legacy_total in
      update_progress
        {
          label = "Migrating sessions";
          numerator = Some migrated;
          denominator = Some denominator;
        };
      let* () =
        import_next_database db options (fun completed ->
            update_progress
              {
                label = "Migrating sessions";
                numerator = Some (migrated + completed);
                denominator = Some denominator;
              })
      in
      update_progress
        {
          label = "Migrating sessions";
          numerator = Some (migrated + source_total);
          denominator = Some denominator;
        };
      let projects = ref (Project_store.all_id_worktree db) in
      let directories = ref [] in
      let lookup_timed_out = ref false in
      let rec loop () =
        let* state = read_state db in
        let cursor =
          match state with Some (Sessions cursor) -> cursor | _ -> None
        in
        let* next =
          let columns =
            [
              "id";
              "project_id";
              "workspace_id";
              "directory";
              "path";
              "time_updated";
            ]
            @
            if duck_enabled () then []
            else
              [
                "EXISTS (SELECT 1 FROM session_v2 WHERE session_v2.id = \
                 session.id)";
              ]
          in
          let* row =
            if duck_enabled () then
              let* rows = source_select db "session" columns in
              let rows =
                match cursor with
                | None -> rows
                | Some cursor ->
                    List.filter
                      (function
                        | Some id :: _ -> id < cursor | _ -> false)
                      rows
              in
              Ok
                (match
                   List.sort
                     (fun a b ->
                       compare
                         (Option.join (List.nth_opt b 0))
                         (Option.join (List.nth_opt a 0)))
                     rows
                 with
                 | row :: _ -> Some row
                 | [] -> None)
            else
              query_one db columns
                ("FROM session"
                ^ (match cursor with
                   | None -> ""
                   | Some cursor ->
                       " WHERE id < " ^ Sqlite_store.sql_text cursor)
                ^ " ORDER BY id DESC LIMIT 1")
          in
          match row with
          | Some ([ Some id; _; _; _; _; _ ] as fields)
            when duck_enabled () ->
              let* present = duck_session_exists db id in
              Ok (Some (fields @ [ Some (if present then "1" else "0") ]))
          | _ -> Ok row
        in
        match next with
        | Some
            [
              Some id;
              Some project_id;
              workspace_id;
              Some directory;
              path;
              Some time_updated;
              Some imported;
            ] ->
            let effective_project =
              if List.mem_assoc project_id !projects then project_id
              else global_project_id
            in
            let directory' =
              if directory = "" || stored_absolute_path directory <> None
              then directory
              else
                Option.value
                  (stored_absolute_path
                     (Option.value
                        (List.assoc_opt effective_project !projects)
                        ~default:root))
                  ~default:""
            in
            let unowned =
              effective_project = global_project_id
              && workspace_id = None && imported = "0"
              && directory' = directory
            in
            if
              unowned && not !lookup_timed_out
              && not (List.mem_assoc directory !directories)
            then begin
              let resolved =
                if directory = "" then None
                else options.resolve_directory directory
              in
              if resolved = None then begin
                lookup_timed_out := true;
                options.on_warning
                  (Printf.sprintf
                     "Stopped resolving V1 session directories after a \
                      timeout: %s"
                     directory)
              end;
              directories := (directory, resolved) :: !directories
            end;
            let owner =
              if unowned then
                Option.join (List.assoc_opt directory !directories)
              else None
            in
            let* () =
              if duck_enabled () then Ok () else exec db "BEGIN;"
            in
            let work =
              (* sqlite: cursor inside the transaction; duck:
                 cursor after the session lands (see header) *)
              let* () =
                if duck_enabled () then Ok ()
                else
                  write_state db ~now:(options.now_ms ())
                    (Sessions (Some id))
              in
              if effective_project <> project_id then
                options.on_warning
                  (Printf.sprintf
                     "Reassigned V1 session with missing project: %s %s" id
                     project_id);
              if directory' <> directory then
                options.on_warning
                  (Printf.sprintf
                     "Replaced relative V1 session directory: %s %s -> %s"
                     id directory directory');
              let* () =
                match owner with
                | Some owner when not (List.mem_assoc owner.project_id !projects) ->
                    Project_store.ensure_owner db
                      ~id:owner.project_id
                      ~worktree:owner.project_canonical
                      ~vcs:owner.project_vcs ~time_active:time_updated
                | _ -> Ok ()
              in
              let owner_project =
                match owner with
                | Some owner -> owner.project_id
                | None -> effective_project
              in
              let owner_path =
                match owner with Some owner -> Some owner.path | None -> path
              in
              let* () =
                if duck_enabled () then
                  let columns =
                    [
                      "id"; "workspace_id"; "parent_id"; "slug"; "title";
                      "version"; "share_url"; "summary_additions";
                      "summary_deletions"; "summary_files";
                      "summary_diffs"; "metadata"; "cost";
                      "tokens_input"; "tokens_output";
                      "tokens_reasoning"; "tokens_cache_read";
                      "tokens_cache_write"; "revert"; "agent"; "model";
                      "time_created"; "time_updated"; "time_compacting";
                      "time_archived";
                    ]
                  in
                  let* rows =
                    source_select_where_eq db "session" columns "id" id
                  in
                  let row =
                    match rows with row :: _ -> Some row | [] -> None
                  in
                  match row with
                  | None ->
                      Error
                        (Sqlite_store.Sqlite_error
                           ("Failed to copy V1 session " ^ id))
                  | Some row ->
                      let values =
                        List.combine columns row
                        @ [
                            ("project_id", Some owner_project);
                            ("directory", Some directory');
                            ("path", owner_path);
                            ("permission", None);
                          ]
                      in
                      Result.map ignore
                        (duck_session_insert_ignore db values)
                else
                  exec db
                    (Printf.sprintf
                       "INSERT OR IGNORE INTO session_v2 (id, project_id, \
                        workspace_id, parent_id, slug, directory, path, \
                        title, version, share_url, summary_additions, \
                        summary_deletions, summary_files, summary_diffs, \
                        metadata, cost, tokens_input, tokens_output, \
                        tokens_reasoning, tokens_cache_read, \
                        tokens_cache_write, revert, permission, agent, \
                        model, time_created, time_updated, \
                        time_compacting, time_archived) SELECT id, %s, \
                        workspace_id, parent_id, slug, %s, %s, title, \
                        version, share_url, summary_additions, \
                        summary_deletions, summary_files, summary_diffs, \
                        metadata, cost, tokens_input, tokens_output, \
                        tokens_reasoning, tokens_cache_read, \
                        tokens_cache_write, revert, NULL, agent, model, \
                        time_created, time_updated, time_compacting, \
                        time_archived FROM session WHERE id = %s;"
                       (Sqlite_store.sql_text owner_project)
                       (Sqlite_store.sql_text directory')
                       (sql_opt owner_path)
                       (Sqlite_store.sql_text id))
              in
              let* copied =
                if duck_enabled () then
                  duck_read "copied session" db (fun duck ->
                      Result.map
                        (function
                          | None -> None
                          | Some cells ->
                          let cell name =
                            let rec find i = function
                              | [] -> None
                              | column :: _ when column = name -> (
                                  match List.nth_opt cells i with
                                  | Some (Duck_db.Text text) -> Some text
                                  | Some (Duck_db.Int n) ->
                                      Some (Int64.to_string n)
                                  | _ -> None)
                              | _ :: tail -> find (i + 1) tail
                            in
                            find 0 Duck_db.session_v2_columns
                          in
                              Some
                                [
                                  cell "agent";
                                  cell "model";
                                  cell "time_updated";
                                ])
                        (Duck_db.session_v2_get_classified duck id))
                else
                  query_one db
                    [ "agent"; "model"; "time_updated" ]
                    ("FROM session_v2 WHERE id = "
                    ^ Sqlite_store.sql_text id)
              in
              match copied with
              | None ->
                  Error
                    (Sqlite_store.Sqlite_error
                       ("Failed to copy V1 session " ^ id))
              | Some [ agent; model; Some copied_updated ] ->
                  let restore_api () =
                    if not api_messages then Ok false
                    else
                      let* last =
                        if duck_enabled () then
                          let* rows =
                            source_select_where_eq db
                              "migration_v1_api_message" [ "seq" ]
                              "session_id" id
                          in
                          Ok
                            (match
                               List.sort
                                 (fun a b ->
                                   let seq row =
                                     Option.value
                                       (Option.bind
                                          (Option.join
                                             (List.nth_opt row 0))
                                          int_of_string_opt)
                                       ~default:0
                                   in
                                   compare (seq b) (seq a))
                                 rows
                             with
                             | row :: _ -> Some row
                             | [] -> None)
                        else
                          query_one db [ "seq" ]
                            ("FROM migration_v1_api_message WHERE \
                              session_id = "
                            ^ Sqlite_store.sql_text id
                            ^ " ORDER BY seq DESC LIMIT 1")
                      in
                      match int_of_row last with
                      | None -> Ok false
                      | Some last_seq ->
                          let* () =
                            if duck_enabled () then
                              let* rows =
                                source_select_where_eq db
                                  "migration_v1_api_message"
                                  [
                                    "id"; "session_id"; "type"; "seq";
                                    "time_created"; "time_updated"; "data";
                                  ]
                                  "session_id" id
                              in
                              List.fold_left
                                (fun acc row ->
                                  let* () = acc in
                                  match row with
                                  | [
                                      Some mid;
                                      Some sid;
                                      Some type_;
                                      Some seq;
                                      Some created;
                                      Some updated;
                                      Some data;
                                    ] ->
                                      duck_message_insert_ignore db
                                        {
                                          Duck_db.sm_id = mid;
                                          sm_session_id = sid;
                                          sm_type = type_;
                                          sm_seq =
                                            Option.value
                                              (int_of_string_opt seq)
                                              ~default:0;
                                          sm_created =
                                            Option.value
                                              (Int64.of_string_opt created)
                                              ~default:0L;
                                          sm_updated =
                                            Option.value
                                              (Int64.of_string_opt updated)
                                              ~default:0L;
                                          sm_data = data;
                                        }
                                  | _ -> Ok ())
                                (Ok ()) rows
                            else
                              exec db
                                (Printf.sprintf
                                   "INSERT INTO session_message (id, \
                                    session_id, type, seq, time_created, \
                                    time_updated, data) SELECT id, \
                                    session_id, type, seq, time_created, \
                                    time_updated, data FROM \
                                    migration_v1_api_message WHERE \
                                    session_id = %s ON CONFLICT DO NOTHING;"
                                   (Sqlite_store.sql_text id))
                          in
                          let* () =
                            upsert_event_sequence db id last_seq
                              ~only_raise:true
                          in
                          Ok true
                  in
                  let* restored = restore_api () in
                  if restored then Ok ()
                  else
                    let* message_rows =
                      source_select_where_eq db "message"
                        [
                          "id";
                          "session_id";
                          "time_created";
                          "time_updated";
                          "data";
                        ]
                        "session_id" id
                    in
                    let* part_rows =
                      source_select_where_eq db "part"
                        [
                          "id";
                          "message_id";
                          "session_id";
                          "time_created";
                          "time_updated";
                          "data";
                        ]
                        "session_id" id
                    in
                    let source_messages =
                      List.filter_map
                        (function
                          | [
                              Some mid;
                              Some sid;
                              Some created;
                              Some updated;
                              Some data;
                            ] ->
                              Some
                                {
                                  id = mid;
                                  session_id = sid;
                                  time_created =
                                    Option.value (int_of_string_opt created)
                                      ~default:0;
                                  time_updated =
                                    Option.value (int_of_string_opt updated)
                                      ~default:0;
                                  data;
                                }
                          | _ -> None)
                        message_rows
                    in
                    let source_parts =
                      List.filter_map
                        (function
                          | [
                              Some pid;
                              Some mid;
                              Some sid;
                              Some created;
                              Some updated;
                              Some data;
                            ] ->
                              Some
                                {
                                  part_id = pid;
                                  message_id = mid;
                                  part_session_id = sid;
                                  part_time_created =
                                    Option.value (int_of_string_opt created)
                                      ~default:0;
                                  part_time_updated =
                                    Option.value (int_of_string_opt updated)
                                      ~default:0;
                                  part_data = data;
                                }
                          | _ -> None)
                        part_rows
                    in
                    let model_json =
                      Option.bind model (fun text ->
                          Result.to_option (Json.parse text))
                    in
                    let transformed =
                      transform_session
                        ~session:{ id; agent; model = model_json }
                        ~messages:source_messages ~parts:source_parts
                    in
                    List.iter
                      (fun (warning : warning) ->
                        options.on_warning
                          (Printf.sprintf "Skipped V1 migration row: %s %s"
                             warning.reason warning.session_id))
                      transformed.warnings;
                    let* () =
                      if duck_enabled () then
                        let* _ =
                          with_duck "delete session messages" db
                            (fun duck ->
                              Duck_db
                              .session_message_delete_session_classified
                                duck id)
                        in
                        Ok ()
                      else
                        exec db
                          ("DELETE FROM session_message WHERE session_id = "
                          ^ Sqlite_store.sql_text id ^ ";")
                    in
                    let* () =
                      List.fold_left
                        (fun acc (message : projected) ->
                          let* () = acc in
                          if duck_enabled () then
                            with_duck "insert message" db (fun duck ->
                                Duck_db.session_message_insert_classified
                                  duck
                                  {
                                    Duck_db.sm_id = message.id;
                                    sm_session_id = message.session_id;
                                    sm_type = message.type_;
                                    sm_seq = message.seq;
                                    sm_created =
                                      Int64.of_int message.time_created;
                                    sm_updated =
                                      Int64.of_int message.time_updated;
                                    sm_data =
                                      Json.to_string message.data;
                                  })
                          else
                            exec db
                              (Printf.sprintf
                                 "INSERT INTO session_message (id, \
                                  session_id, type, seq, time_created, \
                                  time_updated, data) VALUES (%s, %s, %s, \
                                  %d, %d, %d, %s);"
                                 (Sqlite_store.sql_text message.id)
                                 (Sqlite_store.sql_text message.session_id)
                                 (Sqlite_store.sql_text message.type_)
                                 message.seq message.time_created
                                 message.time_updated
                                 (Sqlite_store.sql_text
                                    (Json.to_string message.data))))
                        (Ok ()) transformed.messages
                    in
                    let update = transformed.session in
                    let* () =
                      if duck_enabled () then
                        with_duck "update session" db (fun duck ->
                            Result.bind
                              (Duck_db.session_v2_get_classified duck
                                 id)
                              (function
                                | None ->
                                    Error
                                      (Duck_db.classified
                                         Duck_db.Other_error
                                         ("Failed to copy V1 session "
                                          ^ id))
                                | Some cells ->
                                let sets =
                                  [
                                    ( "agent",
                                      match update.agent with
                                      | Some agent -> Duck_db.Text agent
                                      | None -> Duck_db.Null );
                                    ( "model",
                                      match
                                        Option.map Json.to_string
                                          update.model
                                      with
                                      | Some model -> Duck_db.Text model
                                      | None -> Duck_db.Null );
                                    ( "cost",
                                      Duck_db.Text
                                        (Printf.sprintf "%.15g"
                                           update.cost) );
                                    ( "tokens_input",
                                      Duck_db.Int
                                        (Int64.of_float update.tokens_input) );
                                    ( "tokens_output",
                                      Duck_db.Int
                                        (Int64.of_float update.tokens_output) );
                                    ( "tokens_reasoning",
                                      Duck_db.Int
                                        (Int64.of_float update.tokens_reasoning) );
                                    ( "tokens_cache_read",
                                      Duck_db.Int
                                        (Int64.of_float update.tokens_cache_read) );
                                    ( "tokens_cache_write",
                                      Duck_db.Int
                                        (Int64.of_float update.tokens_cache_write) );
                                    ("revert", Duck_db.Null);
                                    ("time_compacting", Duck_db.Null);
                                    ( "time_updated",
                                      match
                                        Int64.of_string_opt copied_updated
                                      with
                                      | Some n -> Duck_db.Int n
                                      | None ->
                                          Duck_db.Text copied_updated );
                                  ]
                                in
                                let cells =
                                  List.mapi
                                    (fun i column ->
                                      match List.assoc_opt column sets with
                                      | Some cell -> cell
                                      | None -> List.nth cells i)
                                    Duck_db.session_v2_columns
                                in
                                Duck_db.session_v2_upsert_classified
                                  duck cells))
                      else
                        exec db
                          (Printf.sprintf
                             "UPDATE session_v2 SET agent = %s, model = %s, \
                              cost = %s, tokens_input = %s, tokens_output \
                              = %s, tokens_reasoning = %s, \
                              tokens_cache_read = %s, tokens_cache_write = \
                              %s, revert = NULL, time_compacting = NULL, \
                              time_updated = %s WHERE id = %s;"
                             (sql_opt update.agent)
                             (sql_opt
                                (Option.map Json.to_string update.model))
                             (Printf.sprintf "%.15g" update.cost)
                             (Printf.sprintf "%.15g" update.tokens_input)
                             (Printf.sprintf "%.15g" update.tokens_output)
                             (Printf.sprintf "%.15g"
                                update.tokens_reasoning)
                             (Printf.sprintf "%.15g"
                                update.tokens_cache_read)
                             (Printf.sprintf "%.15g"
                                update.tokens_cache_write)
                             copied_updated
                             (Sqlite_store.sql_text id))
                    in
                    upsert_event_sequence db id transformed.watermark
                      ~only_raise:false
              | Some _ ->
                  Error
                    (Sqlite_store.Sqlite_error
                       ("Failed to copy V1 session " ^ id))
            in
            (match work with
             | Ok () ->
                 let* () =
                   if duck_enabled () then
                     write_state db ~now:(options.now_ms ())
                       (Sessions (Some id))
                   else exec db "COMMIT;"
                 in
                 (match owner with
                  | Some owner
                    when not (List.mem_assoc owner.project_id !projects) ->
                      projects :=
                        (owner.project_id, owner.project_canonical)
                        :: !projects
                  | _ -> ());
                 (match !runtime_state with
                  | `Running progress ->
                      runtime_state :=
                        `Running
                          {
                            progress with
                            numerator =
                              Some
                                (Option.value progress.numerator ~default:0
                                + 1);
                          }
                  | _ -> ());
                 loop ()
             | Error _ as error ->
                 if not (duck_enabled ()) then
                   ignore (exec db "ROLLBACK;");
                 error)
        | _ -> Ok ()
      in
      let* () = loop () in
      if duck_enabled () then
        (* source file untouched: migration_v1_api_message stays,
           the completed duck kv state stops any rerun *)
        let* () =
          write_state db ~now:(options.now_ms ()) Completed_state
        in
        Ok Completed
      else
        let* () = exec db "BEGIN;" in
        let finish =
          let* () =
            if api_messages then
              exec db "DROP TABLE migration_v1_api_message;"
            else Ok ()
          in
          write_state db ~now:(options.now_ms ()) Completed_state
        in
        (match finish with
         | Ok () ->
             let* () = exec db "COMMIT;" in
             Ok Completed
         | Error _ as error ->
             ignore (exec db "ROLLBACK;");
             error)

(* layer: fork run at startup, recording runtime state. Synchronous
   here; the caller decides when to invoke it. *)
let run_layer db options =
  runtime_state :=
    `Running { label = "Clearing old events"; numerator = None; denominator = None };
  match run db options with
  | Ok _ as result ->
      runtime_state := `Idle;
      result
  | Error error ->
      runtime_state := `Error (Sqlite_store.error_to_string error);
      Error error

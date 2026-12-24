(* Session full-text search, mirroring opencode's
   packages/core/src/session/{search,search-index,search-build}.ts:
   a SQLite-maintained FTS5 index (porter unicode61 remove_diacritics
   2) over session titles and user/assistant/compaction text, kept
   current by triggers on session_v2/session_message/session_part,
   built in chunks with the cursor in kv key [session.search], and
   queried with bm25(session_search, 3.0, 2.0, 1.5, 1.0).

   Layouts: [compact] is a contentless FTS5 table
   (contentless_delete, SQLite 3.43+); [text] keeps the indexed text
   in session_search_document for older SQLite, at about three times
   the size. [ensure] probes which layout this SQLite can create. *)

let version = 1
let max_text = 64 * 1024
let max_chunk_bytes = 1024 * 1024
let chunk_limit = 50
let snippet_context = 120
let max_matches_per_session = 3
let state_key = "session.search"
let index_unavailable = "Session search index is unavailable."

type layout = Compact | Text

let layout_name = function Compact -> "compact" | Text -> "text"

let layout_of_name = function
  | "compact" -> Some Compact
  | "text" -> Some Text
  | _ -> None

type state = {
  version : int;
  layout : layout;
  status : [ `Building | `Done | `Failed ];
  phase : [ `Titles | `Messages ];
  after : string option;
  processed : int;
  total : int;
  skipped : int;
  error : string option;
}

type ensured =
  | Newer
  | Unsupported of string
  | Ready of state

(* Letters the tokenizer's remove_diacritics leaves alone because they
   aren't a base letter plus a mark, as in Lucene's ASCII folding. *)
let folds =
  [
    ("đ", "d"); ("Đ", "D"); ("ð", "d"); ("Ð", "D"); ("ł", "l");
    ("Ł", "L"); ("ø", "o"); ("Ø", "O"); ("ħ", "h"); ("Ħ", "H");
    ("ı", "i"); ("ŋ", "n"); ("Ŋ", "N"); ("ß", "ss"); ("æ", "ae");
    ("Æ", "AE"); ("œ", "oe"); ("Œ", "OE"); ("þ", "th"); ("Þ", "TH");
  ]

let replace_all text from into =
  let rec go acc start =
    let rec find i =
      if i + String.length from > String.length text then None
      else if String.sub text i (String.length from) = from then Some i
      else find (i + 1)
    in
    match find start with
    | None -> acc ^ String.sub text start (String.length text - start)
    | Some i ->
        go
          (acc ^ String.sub text start (i - start) ^ into)
          (i + String.length from)
  in
  if from = "" then text else go "" 0

(* Applies the same extra-letter ASCII folds the source view indexes. *)
let fold_text value =
  List.fold_left (fun text (from, into) -> replace_all text from into) value folds

let columns = "title, summary, user_text, assistant_text"
let tokenizer = "tokenize='porter unicode61 remove_diacritics 2'"
let indexed_types = "'user', 'assistant', 'compaction'"

let fold_column column =
  List.fold_left
    (fun text (from, into) ->
      Printf.sprintf "replace(%s, '%s', '%s')" text from into)
    column folds
  ^ " AS " ^ column

(* One row per title or message with text to index: user text, a
   finished assistant's text (part rows, then inline content), a
   completed compaction's summary. Rows that are not JSON objects are
   passed rather than failing the write that queued them; each column
   keeps its first [max_text] characters. *)
let source_view =
  Printf.sprintf
    "CREATE VIEW session_search_source AS\n\
     SELECT source_id, session_id, %s, %s, %s, %s FROM (\n\
    \  SELECT id AS source_id, id AS session_id, substr(title, 1, %d) AS title, NULL AS summary, NULL AS user_text, NULL AS assistant_text\n\
    \  FROM session_v2 WHERE trim(coalesce(title, '')) <> ''\n\
    \  UNION ALL\n\
    \  SELECT m.id, m.session_id, NULL,\n\
    \    CASE WHEN m.type = 'compaction' AND json_extract(m.data, '$.status') = 'completed'\n\
    \      THEN nullif(substr(json_extract(m.data, '$.summary'), 1, %d), '') END,\n\
    \    CASE WHEN m.type = 'user' THEN nullif(substr(json_extract(m.data, '$.text'), 1, %d), '') END,\n\
    \    CASE WHEN m.type = 'assistant' AND json_extract(m.data, '$.time.completed') IS NOT NULL THEN substr((\n\
    \      SELECT group_concat(t, char(10) || char(10)) FROM (\n\
    \        SELECT 0 AS o, p.ordinal AS k, substr(json_extract(p.data, '$.text'), 1, %d) AS t\n\
    \        FROM session_part AS p WHERE p.message_id = m.id AND p.type = 'text' AND json_valid(p.data)\n\
    \        UNION ALL\n\
    \        SELECT 1, c.key, substr(json_extract(m.data, c.fullkey || '.text'), 1, %d)\n\
    \        FROM json_each(m.data, '$.content') AS c WHERE json_extract(m.data, c.fullkey || '.type') = 'text'\n\
    \        ORDER BY 1, 2\n\
    \      ) WHERE trim(t) <> ''\n\
    \    ), 1, %d) END\n\
    \  FROM session_message AS m\n\
    \  WHERE m.type IN (%s) AND json_valid(m.data) AND json_type(m.data) = 'object'\n\
     ) WHERE coalesce(title, summary, user_text, assistant_text) IS NOT NULL"
    (fold_column "title") (fold_column "summary") (fold_column "user_text")
    (fold_column "assistant_text") max_text max_text max_text max_text max_text
    max_text indexed_types

(* OR and CASE short-circuit, so json_extract never sees invalid JSON. *)
let finished row =
  Printf.sprintf
    "(%s.type <> 'assistant' OR NOT json_valid(%s.data) OR json_extract(%s.data, '$.time.completed') IS NOT NULL)"
    row row row

let parent_finished row =
  Printf.sprintf
    "EXISTS (SELECT 1 FROM session_message AS m WHERE m.id = %s.message_id AND m.type = 'assistant' AND json_valid(m.data) AND json_extract(m.data, '$.time.completed') IS NOT NULL)"
    row

let remove_sql layout id =
  match layout with
  | Compact ->
      Printf.sprintf
        "DELETE FROM session_search WHERE rowid = (SELECT id FROM session_search_document WHERE source_id = %s); DELETE FROM session_search_document WHERE source_id = %s;"
        id id
  | Text ->
      Printf.sprintf "DELETE FROM session_search_document WHERE source_id = %s;" id

(* Compact inserts a document row per existing source, even one
   without text, so the index row can be written from one view read. *)
let reindex_sql layout id session =
  match layout with
  | Compact ->
      Printf.sprintf
        "%s INSERT INTO session_search_document (source_id, session_id) VALUES (%s, %s); INSERT INTO session_search (rowid, %s) SELECT document.id, source.title, source.summary, source.user_text, source.assistant_text FROM session_search_source AS source, session_search_document AS document WHERE source.source_id = %s AND document.source_id = %s;"
        (remove_sql layout id) id session columns id id
  | Text ->
      Printf.sprintf
        "DELETE FROM session_search_document WHERE source_id = %s; INSERT INTO session_search_document (source_id, session_id, %s) SELECT source_id, session_id, %s FROM session_search_source WHERE source_id = %s;"
        id columns columns id

(* A streaming assistant is not indexed until it finishes, so it
   keeps its last finished text meanwhile. *)
let source_triggers layout =
  [
    ( "session_search_message_insert",
      Printf.sprintf
        "AFTER INSERT ON session_message WHEN NEW.type IN (%s) AND %s BEGIN %s END"
        indexed_types (finished "NEW")
        (reindex_sql layout "NEW.id" "NEW.session_id") );
    ( "session_search_message_update",
      Printf.sprintf
        "AFTER UPDATE OF type, data ON session_message WHEN (NEW.type IN (%s) AND %s) OR (OLD.type IN (%s) AND NEW.type NOT IN (%s)) BEGIN %s END"
        indexed_types (finished "NEW") indexed_types indexed_types
        (reindex_sql layout "NEW.id" "NEW.session_id") );
    ( "session_search_message_delete",
      Printf.sprintf "AFTER DELETE ON session_message WHEN OLD.type IN (%s) BEGIN %s END"
        indexed_types (remove_sql layout "OLD.id") );
    ( "session_search_part_insert",
      Printf.sprintf
        "AFTER INSERT ON session_part WHEN NEW.type = 'text' AND %s BEGIN %s END"
        (parent_finished "NEW")
        (reindex_sql layout "NEW.message_id" "NEW.session_id") );
    ( "session_search_part_update",
      Printf.sprintf
        "AFTER UPDATE OF type, data, ordinal ON session_part WHEN (NEW.type = 'text' OR OLD.type = 'text') AND %s BEGIN %s END"
        (parent_finished "NEW")
        (reindex_sql layout "NEW.message_id" "NEW.session_id") );
    ( "session_search_part_delete",
      Printf.sprintf
        "AFTER DELETE ON session_part WHEN OLD.type = 'text' AND EXISTS (SELECT 1 FROM session_v2 AS s WHERE s.id = OLD.session_id) AND %s BEGIN %s END"
        (parent_finished "OLD")
        (reindex_sql layout "OLD.message_id" "OLD.session_id") );
    ( "session_search_session_insert",
      Printf.sprintf
        "AFTER INSERT ON session_v2 WHEN trim(coalesce(NEW.title, '')) <> '' BEGIN %s END"
        (reindex_sql layout "NEW.id" "NEW.id") );
    ( "session_search_session_update",
      Printf.sprintf
        "AFTER UPDATE OF title ON session_v2 WHEN NEW.title IS NOT OLD.title BEGIN %s END"
        (reindex_sql layout "NEW.id" "NEW.id") );
    ( "session_search_session_delete",
      Printf.sprintf "AFTER DELETE ON session_v2 BEGIN %s END"
        (remove_sql layout "OLD.id") );
  ]

let fts_sql name layout =
  match layout with
  | Compact ->
      Printf.sprintf
        "CREATE VIRTUAL TABLE %s USING fts5(%s, content='', contentless_delete=1, %s)"
        name columns tokenizer
  | Text ->
      Printf.sprintf
        "CREATE VIRTUAL TABLE %s USING fts5(%s, content='session_search_document', content_rowid='id', %s)"
        name columns tokenizer

let document_sql = function
  | Compact ->
      "CREATE TABLE session_search_document (id INTEGER PRIMARY KEY, source_id TEXT NOT NULL UNIQUE, session_id TEXT NOT NULL)"
  | Text ->
      Printf.sprintf
        "CREATE TABLE session_search_document (id INTEGER PRIMARY KEY, source_id TEXT NOT NULL UNIQUE, session_id TEXT NOT NULL, %s)"
        columns

let layout_triggers = function
  | Compact -> []
  | Text ->
      [
        ( "session_search_document_insert",
          Printf.sprintf
            "AFTER INSERT ON session_search_document BEGIN INSERT INTO session_search (rowid, %s) VALUES (NEW.id, NEW.title, NEW.summary, NEW.user_text, NEW.assistant_text); END"
            columns );
        ( "session_search_document_delete",
          Printf.sprintf
            "AFTER DELETE ON session_search_document BEGIN INSERT INTO session_search (session_search, rowid, %s) VALUES ('delete', OLD.id, OLD.title, OLD.summary, OLD.user_text, OLD.assistant_text); END"
            columns );
      ]

let expected_objects layout =
  [ "session_search"; "session_search_document"; "session_search_source" ]
  @ List.map fst (source_triggers layout)
  @ List.map fst (layout_triggers layout)

(* --- db helpers over Sqlite_store --- *)

let ( let* ) = Result.bind

let exec db script =
  Result.map_error Sqlite_store.error_to_string (Sqlite_store.exec db script)

let query_rows db columns rest =
  Result.map_error Sqlite_store.error_to_string
    (Sqlite_store.query db columns rest)

let query_one db columns rest =
  Result.map_error Sqlite_store.error_to_string
    (Sqlite_store.query_one db columns rest)

let text = Sqlite_store.sql_text

let immediate db body =
  let* _ = exec db "BEGIN IMMEDIATE;" in
  match body () with
  | Ok _ as ok ->
      let* _ = exec db "COMMIT;" in
      ok
  | Error _ as error ->
      ignore (exec db "ROLLBACK;");
      error

(* --- build state in kv --- *)

let state_to_json state =
  Json.Object
    ([
       ("version", Json.Number (string_of_int state.version));
       ("layout", Json.String (layout_name state.layout));
       ( "status",
         Json.String
           (match state.status with
           | `Building -> "building"
           | `Done -> "done"
           | `Failed -> "failed") );
       ( "phase",
         Json.String
           (match state.phase with `Titles -> "titles" | `Messages -> "messages")
       );
     ]
    @ (match state.after with
      | Some after -> [ ("after", Json.String after) ]
      | None -> [])
    @ [
        ("processed", Json.Number (string_of_int state.processed));
        ("total", Json.Number (string_of_int state.total));
        ("skipped", Json.Number (string_of_int state.skipped));
      ]
    @ match state.error with
      | Some error -> [ ("error", Json.String error) ]
      | None -> [])

let state_of_json = function
  | Json.Object fields -> (
      let int_field name =
        Option.bind (List.assoc_opt name fields) Json.as_int
      in
      let string_field name =
        match List.assoc_opt name fields with
        | Some (Json.String value) -> Some value
        | _ -> None
      in
      match
        ( int_field "version",
          Option.bind (string_field "layout") layout_of_name,
          string_field "status",
          string_field "phase",
          int_field "processed",
          int_field "total",
          int_field "skipped" )
      with
      | ( Some version,
          Some layout,
          Some status,
          Some phase,
          Some processed,
          Some total,
          Some skipped ) ->
          let status =
            match status with
            | "building" -> Some `Building
            | "done" -> Some `Done
            | "failed" -> Some `Failed
            | _ -> None
          in
          let phase =
            match phase with
            | "titles" -> Some `Titles
            | "messages" -> Some `Messages
            | _ -> None
          in
          Option.bind status (fun status ->
              Option.map
                (fun phase ->
                  {
                    version;
                    layout;
                    status;
                    phase;
                    after = string_field "after";
                    processed;
                    total;
                    skipped;
                    error = string_field "error";
                  })
                phase)
      | _ -> None)
  | _ -> None

(* A state this version can't decode still reports its version, so a
   newer index is recognized. *)
let read_state db =
  let* row = query_one db [ "value" ] ("FROM kv WHERE key = " ^ text state_key) in
  Ok
    (match row with
    | Some [ Some value ] -> (
        match Json.parse value with
        | Ok json -> (
            match state_of_json json with
            | Some _ as state -> `State state
            | None -> (
                match Json.find "version" json with
                | Some value -> (
                    match Json.as_int value with
                    | Some version -> `Version version
                    | None -> `None)
                | None -> `None))
        | Error _ -> `None)
    | _ -> `None)

let write_state db state =
  let now = Int64.to_string (Message.now_ms ()) in
  let* _ =
    exec db
      (Printf.sprintf
         "INSERT INTO kv (key, value, time_created, time_updated) VALUES (%s, %s, %s, %s) ON CONFLICT(key) DO UPDATE SET value = excluded.value, time_updated = excluded.time_updated;"
         (text state_key)
         (text (Json.to_string (state_to_json state)))
         now now)
  in
  Ok ()

let current = function
  | `State (Some state) when state.version = version -> Some state
  | _ -> None

let total_count db =
  let* row =
    query_one db
      [ "(SELECT count(*) FROM session_v2) + (SELECT count(*) FROM session_message)" ]
      ""
  in
  Ok
    (match row with
    | Some [ Some count ] -> Option.value (int_of_string_opt count) ~default:0
    | _ -> 0)

(* --- ensure / build --- *)

let object_names db =
  let* rows =
    query_rows db [ "name" ]
      "FROM sqlite_master WHERE name GLOB 'session_search*' AND type IN ('table', 'view', 'trigger')"
  in
  Ok (List.filter_map (function [ name ] -> name | _ -> None) rows)

(* The triggers read sources with the JSON functions, and the index
   must open. Returns why not, if not. *)
let probe db index =
  match
    exec db
      "SELECT json_extract('{\"a\":[1]}', '$.a'), json_valid('{}'), json_type('{}'), (SELECT count(*) FROM json_each('[1]'));"
  with
  | Error reason -> Some reason
  | Ok _ ->
      if not index then None
      else
        match exec db "SELECT rowid FROM session_search WHERE rowid = 0;" with
        | Error reason -> Some reason
        | Ok _ -> None

(* [None] when this SQLite can create the layout's FTS table. *)
let creatable db layout =
  match
    immediate db (fun () ->
        let* _ = exec db (fts_sql "session_search_probe" layout ^ ";") in
        let* _ = exec db "DROP TABLE session_search_probe;" in
        Ok ())
  with
  | Ok () -> None
  | Error reason -> Some reason

let unlink db =
  let* rows =
    query_rows db [ "name" ]
      "FROM sqlite_master WHERE type = 'trigger' AND name GLOB 'session_search*'"
  in
  let* () =
    List.fold_left
      (fun acc row ->
        let* () = acc in
        match row with
        | [ Some name ] ->
            let* _ = exec db ("DROP TRIGGER " ^ name ^ ";") in
            Ok ()
        | _ -> Ok ())
      (Ok ()) rows
  in
  let* _ = exec db "DROP VIEW IF EXISTS session_search_source;" in
  Ok ()

let link db layout =
  let* _ = exec db (source_view ^ ";") in
  List.fold_left
    (fun acc (name, body) ->
      let* () = acc in
      let* _ = exec db (Printf.sprintf "CREATE TRIGGER %s %s;" name body) in
      Ok ())
    (Ok ())
    (layout_triggers layout @ source_triggers layout)

let reset db layout =
  let* () = unlink db in
  let* _ = exec db "DROP TABLE IF EXISTS session_search;" in
  let* _ = exec db "DROP TABLE IF EXISTS session_search_document;" in
  let* _ = exec db (document_sql layout ^ ";") in
  let* _ = exec db (fts_sql "session_search" layout ^ ";") in
  link db layout

(* Creates the index and its triggers, or recreates them when the
   version is older or an object is gone, and starts a build. An
   index from a newer version is left alone. *)
let ensure db =
  let* names = object_names db in
  match probe db (List.mem "session_search" names) with
  | Some reason -> Ok (Unsupported reason)
  | None -> (
      let* before = read_state db in
      match before with
      | `Version newer when newer > version -> Ok Newer
      | `State (Some state) when state.version > version -> Ok Newer
      | _ -> (
          match current before with
          | Some state
            when List.for_all
                   (fun name -> List.mem name names)
                   (expected_objects state.layout) ->
              Ok (Ready state)
          | _ ->
              (* An index this version built keeps its layout while
                 this SQLite can still create it. *)
              let kept =
                match current before with
                | Some state when creatable db state.layout = None ->
                    Some state.layout
                | _ -> None
              in
              let layout =
                match kept with
                | Some layout -> Ok layout
                | None -> (
                    match creatable db Compact with
                    | None -> Ok Compact
                    | Some _ -> (
                        match creatable db Text with
                        | None -> Ok Text
                        | Some reason -> Error reason))
              in
              match layout with
              | Error reason -> Ok (Unsupported reason)
              | Ok layout ->
                  immediate db (fun () ->
                      let* state = read_state db in
                      match state with
                      | `Version newer when newer > version -> Ok Newer
                      | `State (Some state) when state.version > version ->
                          Ok Newer
                      | _ -> (
                          let* present = object_names db in
                          match current state with
                          | Some state
                            when state.layout = layout
                                 && List.for_all
                                      (fun name -> List.mem name present)
                                      (expected_objects layout) ->
                              Ok (Ready state)
                          | _ ->
                              let* () = reset db layout in
                              let* total = total_count db in
                              let next =
                                {
                                  version;
                                  layout;
                                  status = `Building;
                                  phase = `Titles;
                                  after = None;
                                  processed = 0;
                                  total;
                                  skipped = 0;
                                  error = None;
                                }
                              in
                              let* () = write_state db next in
                              Ok (Ready next)))))

(* Bulk-reindexes a batch of sources using bound IN lists on
   source.source_id, so SQLite pushes id = ? into both arms of the
   source view on SQLite < 3.46 as well. *)
let reindex_batch db layout rows =
  let rec chunks acc = function
    | [] -> List.rev acc
    | rows ->
        let rec take n acc = function
          | [] -> (List.rev acc, [])
          | row :: rest ->
              if n = 0 then (List.rev acc, row :: rest)
              else take (n - 1) (row :: acc) rest
        in
        let batch, rest = take chunk_limit [] rows in
        chunks (batch :: acc) rest
  in
  List.fold_left
    (fun acc batch ->
      let* () = acc in
      let ids =
        String.concat ", " (List.map (fun (id, _) -> text id) batch)
      in
      match layout with
      | Text ->
          let* _ =
            exec db
              (Printf.sprintf
                 "DELETE FROM session_search_document WHERE source_id IN (%s);"
                 ids)
          in
          let* _ =
            exec db
              (Printf.sprintf
                 "INSERT INTO session_search_document (source_id, session_id, %s) SELECT source_id, session_id, %s FROM session_search_source WHERE source_id IN (%s);"
                 columns columns ids)
          in
          Ok ()
      | Compact ->
          let values =
            String.concat ", "
              (List.map
                 (fun (id, session) ->
                   Printf.sprintf "(%s, %s)" (text id) (text session))
                 batch)
          in
          let* _ =
            exec db
              (Printf.sprintf
                 "DELETE FROM session_search WHERE rowid IN (SELECT id FROM session_search_document WHERE source_id IN (%s));"
                 ids)
          in
          let* _ =
            exec db
              (Printf.sprintf
                 "DELETE FROM session_search_document WHERE source_id IN (%s);"
                 ids)
          in
          let* _ =
            exec db
              (Printf.sprintf
                 "INSERT INTO session_search_document (source_id, session_id) VALUES %s;"
                 values)
          in
          let* _ =
            exec db
              (Printf.sprintf
                 "INSERT INTO session_search (rowid, %s) SELECT document.id, source.title, source.summary, source.user_text, source.assistant_text FROM session_search_source AS source JOIN session_search_document AS document ON document.source_id = source.source_id WHERE source.source_id IN (%s);"
                 columns ids)
          in
          Ok ())
    (Ok ()) (chunks [] rows)

(* The first message always fits, so a larger one still progresses. *)
let budget rows =
  let rec go picked bytes = function
    | [] -> List.rev picked
    | ((_, _, _, size) as row) :: rest ->
        if picked <> [] && bytes + size > max_chunk_bytes then List.rev picked
        else go (row :: picked) (bytes + size) rest
  in
  go [] 0 rows

(* Indexes the next chunk of the build and advances the cursor in
   the same IMMEDIATE transaction. Titles first (ascending ID is
   newest first), then messages descending, stopping at
   [max_chunk_bytes] of stored rows. [skip] passes the next rows
   without indexing them. *)
let build_chunk db ?(limit = chunk_limit) ?(skip = false) () =
  immediate db (fun () ->
      let* raw = read_state db in
      match current raw with
      | Some state when state.status = `Building ->
          let counted visited =
            if skip then
              {
                state with
                processed = state.processed + visited;
                skipped = state.skipped + visited;
              }
            else { state with processed = state.processed + visited }
          in
          (match state.phase with
          | `Titles ->
              let after =
                match state.after with
                | None -> "1 = 1"
                | Some after -> "id > " ^ text after
              in
              let* rows =
                query_rows db [ "id" ]
                  (Printf.sprintf "FROM session_v2 WHERE %s ORDER BY id LIMIT %d"
                     after limit)
              in
              let ids = List.filter_map (function [ id ] -> id | _ -> None) rows in
              let* () =
                if ids <> [] && not skip then
                  reindex_batch db state.layout
                    (List.map (fun id -> (id, id)) ids)
                else Ok ()
              in
              let next = counted (List.length ids) in
              let next =
                if List.length ids < limit then
                  { next with phase = `Messages; after = None }
                else
                  {
                    next with
                    after =
                      (match List.rev ids with last :: _ -> Some last | [] -> None);
                  }
              in
              let* () = write_state db next in
              Ok false
          | `Messages ->
              (* octet_length needs SQLite 3.43+, like compact. *)
              let size =
                match state.layout with Compact -> "octet_length" | Text -> "length"
              in
              let before =
                match state.after with
                | None -> "1 = 1"
                | Some after -> "id < " ^ text after
              in
              let* rows =
                query_rows db
                  [
                    "message.id";
                    "message.session_id";
                    Printf.sprintf
                      "CASE WHEN message.type IN (%s) THEN 1 ELSE 0 END"
                      indexed_types;
                    Printf.sprintf
                      "CASE WHEN message.type IN (%s) THEN %s(message.data) + coalesce((SELECT sum(%s(part.data)) FROM session_part AS part WHERE part.message_id = message.id), 0) ELSE 0 END"
                      indexed_types size size;
                  ]
                  (Printf.sprintf
                     "FROM session_message AS message WHERE %s ORDER BY message.id DESC LIMIT %d"
                     before limit)
              in
              let candidates =
                List.filter_map
                  (function
                    | [ Some id; Some session; Some indexed; Some bytes ] ->
                        Some
                          ( id,
                            session,
                            indexed = "1",
                            Option.value (int_of_string_opt bytes) ~default:0 )
                    | _ -> None)
                  rows
              in
              let picked = budget candidates in
              let indexed =
                List.filter_map
                  (fun (id, session, is_indexed, _) ->
                    if is_indexed then Some (id, session) else None)
                  picked
              in
              let* () =
                if indexed <> [] && not skip then
                  reindex_batch db state.layout indexed
                else Ok ()
              in
              let last =
                match List.rev picked with
                | (id, _, _, _) :: _ -> Some id
                | [] -> None
              in
              let done_ =
                last = None
                || (List.length candidates < limit
                   && List.length picked = List.length candidates)
              in
              let next = counted (List.length picked) in
              let next =
                if done_ then { next with status = `Done }
                else { next with after = last }
              in
              let* () = write_state db next in
              Ok done_)
      | _ -> Ok true)

(* Marks the build failed for this version, so it is not retried
   until the version changes or [retry]. *)
let fail db error =
  immediate db (fun () ->
      let* raw = read_state db in
      match current raw with
      | Some state when state.status = `Building ->
          write_state db { state with status = `Failed; error = Some error }
      | _ -> Ok ())

(* Restarts a failed build from the beginning. *)
let retry db =
  immediate db (fun () ->
      let* raw = read_state db in
      match current raw with
      | Some state when state.status = `Failed ->
          write_state db
            {
              state with
              status = `Building;
              phase = `Titles;
              after = None;
              processed = 0;
              skipped = 0;
              error = None;
            }
      | _ -> Ok ())

let state db =
  let* raw = read_state db in
  Ok (current raw)

(* Drives [ensure] + [build_chunk] to completion (the search-build
   loop): busy/locked waits, a failing chunk is skipped once, then
   the build is marked failed. *)
let build_all db =
  if Duck_backend.enabled () then Ok ()
  else
  match ensure db with
  | Error _ as error -> error
  | Ok (Unsupported reason) -> Error reason
  | Ok Newer -> Ok ()
  | Ok (Ready state) ->
      if state.status <> `Building then Ok ()
      else
        let rec go skipped =
          match build_chunk db ~skip:skipped () with
          | Ok true -> Ok ()
          | Ok false -> go false
          | Error message ->
              if skipped then
                let* () = fail db message in
                Error message
              else go true
        in
        go false

(* --- query (search.ts) --- *)

let clamp value low high = min high (max low value)

let format_time ms =
  let tm = Unix.gmtime (Int64.to_float ms /. 1000.) in
  Printf.sprintf "%04d-%02d-%02d %02d:%02d" (tm.Unix.tm_year + 1900)
    (tm.Unix.tm_mon + 1) tm.Unix.tm_mday tm.Unix.tm_hour tm.Unix.tm_min

let normalize_dir directory =
  let trimmed =
    let rec trim_left i =
      if i < String.length directory
         && (directory.[i] = ' ' || directory.[i] = '\t'
            || directory.[i] = '\n' || directory.[i] = '\r')
      then trim_left (i + 1)
      else i
    in
    let rec trim_right i =
      if i > 0
         && (directory.[i - 1] = ' ' || directory.[i - 1] = '\t'
            || directory.[i - 1] = '\n' || directory.[i - 1] = '\r')
      then trim_right (i - 1)
      else i
    in
    let start = trim_left 0 in
    let stop = trim_right (String.length directory) in
    if stop <= start then "" else String.sub directory start (stop - start)
  in
  let slashed = String.map (fun c -> if c = '\\' then '/' else c) trimmed in
  let rec strip value =
    if String.length value > 0 && value.[String.length value - 1] = '/' then
      strip (String.sub value 0 (String.length value - 1))
    else value
  in
  let stripped = strip slashed in
  if stripped = "" then "/" else stripped

let escape_like value =
  value |> fun v -> replace_all v "\\" "\\\\" |> fun v ->
  replace_all v "%" "\\%" |> fun v -> replace_all v "_" "\\_"

(* Session filter conditions over session_v2 (aliased by the caller
   through [prefix], "" or "session_v2."). *)
let session_conditions ~prefix ?session_id ?project_id ?directory ~subagents () =
  let conditions = ref [] in
  (match session_id with
  | Some id -> conditions := (prefix ^ "id = " ^ text id) :: !conditions
  | None -> ());
  (match project_id with
  | Some id -> conditions := (prefix ^ "project_id = " ^ text id) :: !conditions
  | None -> ());
  (match directory with
  | Some directory ->
      let dir = normalize_dir directory in
      let pattern = if dir = "/" then "/%" else escape_like dir ^ "/%" in
      conditions :=
        Printf.sprintf "(%sdirectory = %s OR %sdirectory LIKE %s ESCAPE '\\')"
          prefix (text dir) prefix (text pattern)
        :: !conditions
  | None -> ());
  if not subagents then
    conditions := (prefix ^ "parent_id IS NULL") :: !conditions;
  List.rev !conditions

let summary_of_row = function
  | [ Some id; title; Some directory; Some created; Some updated; parent ] ->
      let title =
        match title with Some title when title <> "" -> title | _ -> "(untitled)"
      in
      Some
        (Json.Object
           ([
              ("sessionID", Json.String id);
              ("title", Json.String title);
              ("directory", Json.String directory);
              ( "created",
                Json.String
                  (format_time
                     (Option.value (Int64.of_string_opt created) ~default:0L)) );
              ( "updated",
                Json.String
                  (format_time
                     (Option.value (Int64.of_string_opt updated) ~default:0L)) );
            ]
           @ match parent with
             | Some parent -> [ ("parentID", Json.String parent) ]
             | None -> []))
  | _ -> None

let summary_columns prefix =
  [
    prefix ^ "id";
    prefix ^ "title";
    prefix ^ "directory";
    prefix ^ "time_created";
    prefix ^ "time_updated";
    prefix ^ "parent_id";
  ]

type input = {
  query : string option;
  project_id : string option;
  session_id : string option;
  directory : string option;
  subagents : bool option;
  limit : int option;
  offset : int option;
}

let list_sessions db input =
  let limit = clamp (Option.value input.limit ~default:20) 1 100 in
  let offset = max 0 (Option.value input.offset ~default:0) in
  let conditions =
    session_conditions ~prefix:"" ?session_id:input.session_id
      ?project_id:(if input.session_id <> None then None else input.project_id)
      ?directory:input.directory
      ~subagents:
        (if input.session_id <> None then true
         else Option.value input.subagents ~default:false)
      ()
  in
  let where =
    if conditions = [] then ""
    else "WHERE " ^ String.concat " AND " conditions ^ " "
  in
  let* rows =
    query_rows db (summary_columns "")
      (Printf.sprintf
         "FROM session_v2 %sORDER BY time_updated DESC, id DESC LIMIT %d OFFSET %d"
         where (limit + 1) offset)
  in
  let summaries = List.filter_map summary_of_row rows in
  let page = List.filteri (fun i _ -> i < limit) summaries in
  Ok
    (Json.Object
       [
         ( "sessions", Json.Array page );
         ( "next",
           if List.length rows > limit then
             Json.Number (string_of_int (offset + limit))
           else Json.Null );
       ])

(* --- snippet terms --- *)

(* UTF-8 decode to code points with byte offsets. *)
let codepoints text =
  let points = ref [] in
  let i = ref 0 in
  let n = String.length text in
  while !i < n do
    let b = Char.code text.[!i] in
    let len, cp =
      if b < 0x80 then (1, b)
      else if b < 0xe0 && !i + 1 < n then
        (2, ((b land 0x1f) lsl 6) lor (Char.code text.[!i + 1] land 0x3f))
      else if b < 0xf0 && !i + 2 < n then
        ( 3,
          ((b land 0x0f) lsl 12)
          lor ((Char.code text.[!i + 1] land 0x3f) lsl 6)
          lor (Char.code text.[!i + 2] land 0x3f) )
      else if !i + 3 < n then
        ( 4,
          ((b land 0x07) lsl 18)
          lor ((Char.code text.[!i + 1] land 0x3f) lsl 12)
          lor ((Char.code text.[!i + 2] land 0x3f) lsl 6)
          lor (Char.code text.[!i + 3] land 0x3f) )
      else (1, b)
    in
    points := (!i, len, cp) :: !points;
    i := !i + len
  done;
  List.rev !points

let is_letter_or_number cp =
  (cp >= 0x30 && cp <= 0x39)
  || (cp >= 0x41 && cp <= 0x5a)
  || (cp >= 0x61 && cp <= 0x7a)
  || cp >= 0xc0

(* Diacritic stripping for the common Latin-1 / Latin Extended-A
   range (NFD + \p{Diacritic} in the original); combining marks are
   dropped. *)
let strip_diacritic cp =
  if cp >= 0x300 && cp <= 0x36f then None
  else if cp >= 0xc0 && cp <= 0xc5 then Some 'a'
  else if cp = 0xc6 then Some 'a'
  else if cp = 0xc7 then Some 'c'
  else if cp >= 0xc8 && cp <= 0xcb then Some 'e'
  else if cp >= 0xcc && cp <= 0xcf then Some 'i'
  else if cp >= 0xd2 && cp <= 0xd6 then Some 'o'
  else if cp >= 0xd9 && cp <= 0xdc then Some 'u'
  else if cp = 0xdd then Some 'y'
  else if cp >= 0xe0 && cp <= 0xe5 then Some 'a'
  else if cp = 0xe6 then Some 'a'
  else if cp = 0xe7 then Some 'c'
  else if cp >= 0xe8 && cp <= 0xeb then Some 'e'
  else if cp >= 0xec && cp <= 0xef then Some 'i'
  else if cp >= 0xf2 && cp <= 0xf6 then Some 'o'
  else if cp >= 0xf9 && cp <= 0xfc then Some 'u'
  else if cp = 0xfd || cp = 0xff then Some 'y'
  else if cp = 0xf1 then Some 'n'
  else if cp = 0xd1 then Some 'n'
  else None

(* foldText + NFD diacritic strip + lowercase, keeping a map back to
   original byte offsets. ASCII '^' and '`' are Diacritic and go. *)
let normalize_with_offsets value =
  let folded = fold_text value in
  let buffer = Buffer.create (String.length folded) in
  let offsets = ref [] in
  List.iter
    (fun (offset, len, cp) ->
      if cp < 128 then (
        if cp <> 94 && cp <> 96 then (
          Buffer.add_char buffer (Char.lowercase_ascii (Char.chr cp));
          offsets := offset :: !offsets))
      else
        match strip_diacritic cp with
        | Some ascii ->
            Buffer.add_char buffer ascii;
            offsets := offset :: !offsets
        | None ->
            if cp >= 0x300 && cp <= 0x36f then ()
            else (
              Buffer.add_substring buffer folded offset len;
              for _ = 1 to len do
                offsets := offset :: !offsets
              done))
    (codepoints folded);
  (Buffer.contents buffer, Array.of_list (List.rev !offsets))

let normalize_text value = fst (normalize_with_offsets value)

let parse_snippet_terms query =
  let normalized = normalize_text query in
  let terms = ref [] in
  let current = Buffer.create 16 in
  let flush () =
    if Buffer.length current > 0 then (
      let term = Buffer.contents current in
      Buffer.clear current;
      if term <> "and" && term <> "or" && term <> "not"
         && not (List.mem term !terms)
      then terms := term :: !terms)
  in
  List.iter
    (fun (offset, len, cp) ->
      if is_letter_or_number cp then
        Buffer.add_substring current normalized offset len
      else flush ())
    (codepoints normalized);
  flush ();
  List.sort
    (fun a b -> compare (String.length b) (String.length a))
    !terms

(* Strips common English inflection suffixes (including doubled
   consonants like running -> run) for snippet centering. *)
let stem_prefix term =
  let suffixes =
    [ "ies"; "ing"; "ed"; "es"; "s"; "ly"; "er"; "est"; "tion"; "ment"; "ness" ]
  in
  let stripped =
    match
      List.find_opt
        (fun suffix ->
          String.length term > String.length suffix
          && String.sub term
               (String.length term - String.length suffix)
               (String.length suffix)
             = suffix
          && String.length term - String.length suffix >= 3)
        suffixes
    with
    | Some suffix ->
        String.sub term 0 (String.length term - String.length suffix)
    | None -> term
  in
  let base =
    let length = String.length stripped in
    if length >= 4 then
      let last = stripped.[length - 1] in
      if
        last = stripped.[length - 2]
        && String.contains "bcdfghjklmnpqrstvwxyz" last
      then String.sub stripped 0 (length - 1)
      else stripped
    else stripped
  in
  String.sub base 0 (max 3 (String.length base) |> min (String.length base))

(* Porter stemmer (the algorithm behind FTS5's porter
   tokenizer), for the duck scan (phase 20): ASCII-letter
   tokens stem exactly as the sqlite index stems them, so
   term matching stops being the light suffix approximation
   above.  Non-ASCII / alphanumeric tokens keep the light
   path in [token_matches]. *)
let porter_stem word =
  let n = String.length word in
  if n <= 2 then word
  else
    let b = Bytes.of_string word in
    let rec cons i =
      match Bytes.get b i with
      | 'a' | 'e' | 'i' | 'o' | 'u' -> false
      | 'y' -> i = 0 || not (cons (i - 1))
      | _ -> true
    in
    (* measure m of b[0..j]: [C](VC)^m[V] *)
    let measure j =
      let rec skip_cons i =
        if i <= j && cons i then skip_cons (i + 1) else i
      in
      let rec loop i m =
        let i = skip_cons i in
        if i > j then m
        else
          let rec skip_vowel i =
            if i <= j && not (cons i) then skip_vowel (i + 1) else i
          in
          let i = skip_vowel i in
          if i > j then m else loop i (m + 1)
      in
      loop 0 0
    in
    let has_vowel j =
      let rec go i = i <= j && (not (cons i) || go (i + 1)) in
      go 0
    in
    let double_cons j =
      j >= 1 && Bytes.get b j = Bytes.get b (j - 1) && cons j
    in
    let cvc j =
      j >= 2 && cons (j - 2) && not (cons (j - 1)) && cons j
      && (match Bytes.get b j with 'w' | 'x' | 'y' -> false | _ -> true)
    in
    let ends j suffix =
      let len = String.length suffix in
      j + 1 >= len
      && Bytes.sub_string b (j + 1 - len) len = suffix
    in
    let step1 () =
      let j = ref (n - 1) in
      (* 1a *)
      if ends !j "sses" then j := !j - 2
      else if ends !j "ies" then j := !j - 2
      else if ends !j "ss" then ()
      else if ends !j "s" then j := !j - 1;
      (* 1b *)
      let trimmed = ref false in
      if ends !j "eed" then begin
        if measure (!j - 3) > 0 then j := !j - 1
      end
      else if ends !j "ed" && has_vowel (!j - 2) then begin
        j := !j - 2;
        trimmed := true
      end
      else if ends !j "ing" && has_vowel (!j - 3) then begin
        j := !j - 3;
        trimmed := true
      end;
      if !trimmed then begin
        if ends !j "at" || ends !j "bl" || ends !j "iz" then
          Bytes.sub_string b 0 (!j + 1) ^ "e"
        else if
          double_cons !j
          && (match Bytes.get b !j with 'l' | 's' | 'z' -> false | _ -> true)
        then Bytes.sub_string b 0 !j
        else if measure !j = 1 && cvc !j then
          Bytes.sub_string b 0 (!j + 1) ^ "e"
        else Bytes.sub_string b 0 (!j + 1)
      end
      else Bytes.sub_string b 0 (!j + 1)
    in
    let word = step1 () in
    (* steps 2-5 work on the step-1 result *)
    let apply word rules min_m =
      let len = String.length word in
      let rec find = function
        | [] -> word
        | (suffix, replacement) :: rest ->
            let slen = String.length suffix in
            if
              len > slen
              && String.sub word (len - slen) slen = suffix
            then
              let stem = String.sub word 0 (len - slen) in
              (* measure of the stem, via a fresh buffer *)
              let saved = Bytes.to_string b in
              Bytes.blit_string stem 0 b 0 (String.length stem);
              let m = measure (String.length stem - 1) in
              Bytes.blit_string saved 0 b 0 (String.length saved);
              if m > min_m then stem ^ replacement else word
            else find rest
      in
      find rules
    in
    (* 1c: (*v*) y -> i *)
    let word =
      let len = String.length word in
      if len > 1 && word.[len - 1] = 'y' then
        let stem = String.sub word 0 (len - 1) in
        if
          String.exists
            (fun c -> List.mem c [ 'a'; 'e'; 'i'; 'o'; 'u' ])
            stem
        then stem ^ "i"
        else word
      else word
    in
    let word =
      apply word
        [
          ("ational", "ate"); ("tional", "tion"); ("enci", "ence");
          ("anci", "ance"); ("izer", "ize"); ("abli", "able");
          ("alli", "al"); ("entli", "ent"); ("eli", "e");
          ("ousli", "ous"); ("ization", "ize"); ("ation", "ate");
          ("ator", "ate"); ("alism", "al"); ("iveness", "ive");
          ("fulness", "ful"); ("ousness", "ous"); ("aliti", "al");
          ("iviti", "ive"); ("biliti", "ble");
        ]
        0
    in
    let word =
      apply word
        [
          ("icate", "ic"); ("ative", ""); ("alize", "al");
          ("iciti", "ic"); ("ical", "ic"); ("ful", ""); ("ness", "");
        ]
        0
    in
    let word =
      let len = String.length word in
      if
        len > 3
        && String.sub word (len - 3) 3 = "ion"
        && (word.[len - 4] = 's' || word.[len - 4] = 't')
      then
        apply word [ ("ion", "") ] 1
      else
        apply word
          [
            ("al", ""); ("ance", ""); ("ence", ""); ("er", "");
            ("ic", ""); ("able", ""); ("ible", ""); ("ant", "");
            ("ement", ""); ("ment", ""); ("ent", ""); ("ou", "");
            ("ism", ""); ("ate", ""); ("iti", ""); ("ous", "");
            ("ive", ""); ("ize", "");
          ]
          1
    in
    (* 5a *)
    let word =
      let len = String.length word in
      if len > 1 && word.[len - 1] = 'e' then
        let stem = String.sub word 0 (len - 1) in
        let saved = Bytes.to_string b in
        Bytes.blit_string stem 0 b 0 (String.length stem);
        let m = measure (String.length stem - 1) in
        let o = cvc (String.length stem - 1) in
        Bytes.blit_string saved 0 b 0 (String.length saved);
        if m > 1 || (m = 1 && not o) then stem else word
      else word
    in
    (* 5b *)
    let len = String.length word in
    if len > 2 && word.[len - 1] = 'l' && word.[len - 2] = 'l' then
      let stem = String.sub word 0 (len - 1) in
      let saved = Bytes.to_string b in
      Bytes.blit_string stem 0 b 0 (String.length stem);
      let m = measure (String.length stem - 1) in
      Bytes.blit_string saved 0 b 0 (String.length saved);
      if m > 1 then stem else word
    else word

let ascii_alpha text =
  text <> ""
  && String.for_all (fun c -> c >= 'a' && c <= 'z') text

let make_snippet text terms =
  let normalized, offsets = normalize_with_offsets text in
  let find term =
    let rec go i =
      if i + String.length term > String.length normalized then None
      else if String.sub normalized i (String.length term) = term then Some i
      else go (i + 1)
    in
    if term = "" then None else go 0
  in
  let exact = List.find_map find terms in
  let at =
    match exact with
    | Some _ as at -> at
    | None -> List.find_map (fun term -> find (stem_prefix term)) terms
  in
  let origin =
    match at with
    | Some index when index < Array.length offsets -> offsets.(index)
    | _ -> 0
  in
  (* Context is in characters in the original; byte offsets here,
     snapped to code-point boundaries. *)
  let start = max 0 (origin - snippet_context) in
  let start =
    let rec snap i =
      if i < String.length text && Char.code text.[i] land 0xc0 = 0x80 then
        snap (i + 1)
      else i
    in
    snap start
  in
  let stop = min (String.length text) (origin + snippet_context) in
  let stop =
    let rec snap i =
      if i > start && i < String.length text
         && Char.code text.[i] land 0xc0 = 0x80
      then snap (i - 1)
      else i
    in
    snap stop
  in
  let body = String.sub text start (stop - start) in
  let body =
    let buffer = Buffer.create (String.length body) in
    let pending_space = ref false in
    String.iter
      (fun c ->
        if c = ' ' || c = '\t' || c = '\n' || c = '\r' then
          pending_space := Buffer.length buffer > 0
        else (
          if !pending_space then Buffer.add_char buffer ' ';
          pending_space := false;
          Buffer.add_char buffer c))
      body;
    Buffer.contents buffer
  in
  (if start > 0 then "…" else "") ^ body
  ^ if stop < String.length text then "…" else ""

let has_fts_syntax query =
  String.contains query '"' || String.contains query '*'
  ||
  let words =
    String.split_on_char ' ' query
    |> List.concat_map (String.split_on_char '\t')
  in
  List.exists (fun word -> word = "AND" || word = "OR" || word = "NOT") words

let plain_or_query folded =
  let terms =
    String.split_on_char ' ' folded
    |> List.concat_map (fun part -> String.split_on_char '\t' part)
    |> List.concat_map (fun part -> String.split_on_char '\n' part)
    |> List.filter_map (fun raw ->
           let cleaned = replace_all raw "\"" "" in
           if
             List.exists
               (fun (_, _, cp) -> is_letter_or_number cp)
               (codepoints cleaned)
           then Some ("\"" ^ cleaned ^ "\"")
           else None)
  in
  if terms = [] then None else Some (String.concat " OR " terms)

let trim_query query =
  let rec left i =
    if i < String.length query
       && (query.[i] = ' ' || query.[i] = '\t' || query.[i] = '\n'
          || query.[i] = '\r')
    then left (i + 1)
    else i
  in
  let rec right i =
    if i > 0
       && (query.[i - 1] = ' ' || query.[i - 1] = '\t' || query.[i - 1] = '\n'
          || query.[i - 1] = '\r')
    then right (i - 1)
    else i
  in
  let start = left 0 in
  let stop = right (String.length query) in
  if stop <= start then "" else String.sub query start (stop - start)

(* Indexed text of one message row, as extractIndexedText: user
   text, completed compaction summary, assistant text parts. *)
let extract_indexed_text type_ data =
  let cap value =
    if String.length value > max_text then String.sub value 0 max_text
    else value
  in
  match Json.parse data with
  | Error _ -> ""
  | Ok json -> (
      match type_ with
      | "user" -> (
          match Json.find "text" json with
          | Some (Json.String text) -> cap text
          | _ -> "")
      | "compaction" -> (
          match (Json.find "status" json, Json.find "summary" json) with
          | Some (Json.String "completed"), Some (Json.String summary) ->
              cap summary
          | _ -> "")
      | "assistant" -> (
          match Json.find "content" json with
          | Some (Json.Array parts) ->
              parts
              |> List.filter_map (fun part ->
                     match (Json.find "type" part, Json.find "text" part) with
                     | Some (Json.String "text"), Some (Json.String text)
                       when trim_query text <> "" ->
                         Some (cap text)
                     | _ -> None)
              |> String.concat "\n\n" |> cap
          | _ -> "")
      | _ -> "")


(* --- duck degraded scan (duck-db phase 9, aligned phase 20) ---

   With [--db duck], session_v2/session_message/session_part
   rows live in the duck file and the FTS5 triggers never see
   them, so search scans duck rows directly.  Phase 20 aligns
   the ranking with FTS5 bm25(session_search, 3.0, 2.0, 1.5,
   1.0): exact idf (floored at 1e-6), column weight inside tf
   saturation (k1 1.2, b 0.75), corpus statistics global over
   all docs regardless of filters, Porter stemming for ASCII
   terms, and the same hit truncation before grouping; a
   synthetic differential corpus orders identically to the
   sqlite path (test_duck_phase20).  Still explicitly
   degraded, marked [searchBackend: duck-scan-degraded]:
   phrase / prefix / boolean / column-filter FTS syntax is
   parsed and scored per leaf since phase 22 (see below), but
   non-ASCII stemming and diacritic handling only as far as
   the snippet normalization goes, and exact-score ties break
   by updated/id where sqlite leaves them unspecified.  Since
   phase 23 the query path runs on an in-memory inverted
   index (see below) and marks [searchBackend: duck-index];
   the scan remains as the duplicate-id fallback and behind
   OPENCODE_DUCK_FTS=scan.  It does not enter the mainline
   as an FTS replacement; same-query same-order on real
   corpora remains the merge gate.  Explicit sqlite path is
   unchanged. *)

let duck_cell_text cells index =
  match List.nth_opt cells index with
  | Some (Duck_db.Text value) -> Some value
  | _ -> None

let duck_cell_int cells index =
  match List.nth_opt cells index with
  | Some (Duck_db.Int value) -> Some value
  | _ -> None

type duck_session = {
  ds_id : string;
  ds_project : string option;
  ds_parent : string option;
  ds_directory : string;
  ds_title : string option;
  ds_created : int64;
  ds_updated : int64;
}

let duck_session_of_cells cells =
  if List.length cells <> 37 then None
  else
    match duck_cell_text cells 0 with
    | None -> None
    | Some id ->
        Some
          {
            ds_id = id;
            ds_project = duck_cell_text cells 1;
            ds_parent = duck_cell_text cells 3;
            ds_directory =
              Option.value (duck_cell_text cells 7) ~default:"";
            ds_title = duck_cell_text cells 9;
            ds_created =
              Option.value (duck_cell_int cells 27) ~default:0L;
            ds_updated =
              Option.value (duck_cell_int cells 28) ~default:0L;
          }

let duck_sessions duck =
  Duck_db.session_v2_all duck |> List.filter_map duck_session_of_cells

let duck_session_passes input ~subagents session =
  (match input.session_id with
  | Some id -> session.ds_id = id
  | None -> true)
  && (match
        if input.session_id <> None then None else input.project_id
      with
     | Some project -> session.ds_project = Some project
     | None -> true)
  && (match input.directory with
     | Some directory ->
         let dir = normalize_dir directory in
         let actual = normalize_dir session.ds_directory in
         actual = dir
         || (String.length actual > String.length dir
            && String.sub actual 0 (String.length dir + 1) = dir ^ "/")
         || dir = "/"
     | None -> true)
  && (subagents || session.ds_parent = None)

let duck_summary session =
  Json.Object
    ([
       ("sessionID", Json.String session.ds_id);
       ( "title",
         Json.String
           (match session.ds_title with
           | Some title when title <> "" -> title
           | _ -> "(untitled)") );
       ("directory", Json.String session.ds_directory);
       ("created", Json.String (format_time session.ds_created));
       ("updated", Json.String (format_time session.ds_updated));
     ]
    @ match session.ds_parent with
      | Some parent -> [ ("parentID", Json.String parent) ]
      | None -> [])

let duck_with (db : Sqlite_store.t) f =
  Duck_backend.with_duck "session_search" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      if state.Duck_backend.broken <> None then Error index_unavailable
      else f state.Duck_backend.duck)

let list_sessions_duck db input =
  let limit = clamp (Option.value input.limit ~default:20) 1 100 in
  let offset = max 0 (Option.value input.offset ~default:0) in
  duck_with db (fun duck ->
      let subagents =
        if input.session_id <> None then true
        else Option.value input.subagents ~default:false
      in
      let sessions =
        duck_sessions duck
        |> List.filter (duck_session_passes input ~subagents)
        |> List.stable_sort (fun a b ->
               match compare b.ds_updated a.ds_updated with
               | 0 -> compare b.ds_id a.ds_id
               | order -> order)
      in
      let page =
        sessions
        |> List.filteri (fun i _ -> i >= offset && i < offset + limit)
        |> List.map duck_summary
      in
      Ok
        (Json.Object
           [
             ("sessions", Json.Array page);
             ( "next",
               if List.length sessions > offset + limit then
                 Json.Number (string_of_int (offset + limit))
               else Json.Null );
             ("searchBackend", Json.String "duck-scan-degraded");
           ]))

let scan_tokens text =
  let normalized = normalize_text text in
  let tokens = ref [] in
  let current = Buffer.create 16 in
  let flush () =
    if Buffer.length current > 0 then (
      tokens := Buffer.contents current :: !tokens;
      Buffer.clear current)
  in
  List.iter
    (fun (offset, len, cp) ->
      if is_letter_or_number cp then
        Buffer.add_substring current normalized offset len
      else flush ())
    (codepoints normalized);
  flush ();
  List.rev !tokens

let token_matches token term =
  token = term
  || (ascii_alpha token && ascii_alpha term
      && porter_stem token = porter_stem term)
  || ((not (ascii_alpha token && ascii_alpha term))
      && stem_prefix (stem_prefix token)
         = stem_prefix (stem_prefix term))

(* --- duck FTS query syntax (phase 22, extended phase 61) ---

   A query carrying FTS syntax markers (quote, [*], parentheses,
   [col:] filter, uppercase AND/OR/NOT/NEAR, [^], [{...}]) is
   parsed as an FTS5 standard-syntax subset instead of the plain
   OR-of-terms fallback, mirroring how the sqlite path switches
   to a raw MATCH (extended with parentheses/column filters,
   which the sqlite dispatch still treats as plain text -- a
   noted deviation).  Supported: quoted phrases (adjacent,
   stemmed token match; a [^] inside the quotes is a separator,
   as in FTS5), [term*] prefix (the query term is
   Porter-stemmed first, then prefix-matched against stemmed
   document tokens, as sqlite3 3.45 FTS5 does: [running*]
   matches run/runner, [runn*] only runner), AND/OR/binary NOT
   with parentheses and implicit AND between adjacent primaries
   (NOT binds tightest, then AND, then OR; lowercase and/or/not
   are ordinary terms, as in FTS5), and column filters
   [title:]/[summary:]/[user_text:]/[assistant_text:] on a term,
   prefix or phrase.  A [*] inside a phrase is ignored by FTS5
   (the token matches by exact stem), and so here.
   Phase 61 adds the remaining standard-syntax shapes, each
   probed against sqlite3 3.45 FTS5: [NEAR(a b, N)] groups
   (default distance 10; operands are terms, prefixes or
   phrases, at most 16, distance at most 1000000 -- beyond
   that an explicit error, where FTS5 silently overflows),
   [^] initial-token anchors on a term, prefix or phrase
   (also after a column filter), column sets
   [{title summary}:...] and column groups [title:(...)] /
   [{title summary}:(...)]; a column filter nested inside a
   group intersects with the enclosing columns, as in FTS5.
   A bare [NEAR] not followed by [(] is the ordinary term
   "near", as in FTS5; lowercase [near(...)] is an explicit
   error, matching the FTS5 syntax error.  Unsupported
   shapes -- unary NOT, unknown columns, stray
   special characters, malformed syntax -- are explicit errors,
   never silently degraded to plain terms.  Scoring is the
   phase-20 bm25 per leaf (phrase/prefix/column-filtered leaves
   get their own df/idf and occurrence tf, as FTS5 bm25 does;
   an anchored leaf's df/tf count only initial occurrences;
   a NEAR operand's df is its own, its tf only the occurrences
   participating in a within-distance selection, probed
   against FTS5); a leaf contributes only through a satisfied
   subexpression (a failed AND/NOT branch contributes nothing,
   duplicates count per occurrence), matching FTS5 bm25 on the
   synthetic differential corpora (test_duck_phase22,
   test_duck_phase61). *)

type fts_leaf_kind =
  | Fts_term of string
  | Fts_prefix of string
  | Fts_phrase of string list

type fts_leaf = {
  fl_id : int;
  (* [None] is every column; [Some cols] a column filter, set
     or group (possibly empty after intersection: matches
     nothing, as in FTS5) *)
  fl_columns : string list option;
  (* [^] initial-token anchor (phase 61) *)
  fl_anchor : bool;
  fl_kind : fts_leaf_kind;
}

type fts_expr =
  | Fts_leaf of fts_leaf
  | Fts_and of fts_expr * fts_expr
  | Fts_or of fts_expr * fts_expr
  | Fts_not of fts_expr * fts_expr
  (* phase 61: NEAR group, distance and operand leaves *)
  | Fts_near of int * fts_leaf list

exception Fts_query_error of string

let fts_columns = [ "title"; "summary"; "user_text"; "assistant_text" ]

let duck_fts_syntax query =
  let n = String.length query in
  let is_word_char c =
    (c >= 'a' && c <= 'z')
    || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9')
    || c = '_'
  in
  let rec scan i =
    if i >= n then false
    else
      match query.[i] with
      | '"' | '*' | '(' | ')' | '^' | '{' | '}' -> true
      | c
        when (c >= 'a' && c <= 'z')
             || (c >= 'A' && c <= 'Z')
             || c = '_' ->
          let j = ref i in
          while !j < n && is_word_char query.[!j] do
            incr j
          done;
          let word = String.sub query i (!j - i) in
          if List.mem word [ "AND"; "OR"; "NOT"; "NEAR" ] then true
          else if !j < n && query.[!j] = ':' then
            let k = ref (!j + 1) in
            while
              !k < n
              && (query.[!k] = ' ' || query.[!k] = '\t')
            do
              incr k
            done;
            (!k >= n
             || is_word_char query.[!k]
             || query.[!k] = '"' || query.[!k] = '(')
            || scan !j
          else scan !j
      | _ -> scan (i + 1)
  in
  scan 0

let parse_fts_query query =
  let n = String.length query in
  let pos = ref 0 in
  let leaf_count = ref 0 in
  let error fmt =
    Printf.ksprintf
      (fun message -> raise (Fts_query_error message))
      fmt
  in
  let peek () = if !pos < n then Some query.[!pos] else None in
  let skip_ws () =
    while
      !pos < n
      && (query.[!pos] = ' ' || query.[!pos] = '\t'
          || query.[!pos] = '\n' || query.[!pos] = '\r')
    do
      incr pos
    done
  in
  let is_term_char c =
    (c >= 'a' && c <= 'z')
    || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9')
    || c = '_' || Char.code c >= 128
  in
  let read_word () =
    let start = !pos in
    while !pos < n && is_term_char query.[!pos] do
      incr pos
    done;
    String.sub query start (!pos - start)
  in
  let peek_word () =
    skip_ws ();
    if !pos < n && is_term_char query.[!pos] then
      let j = ref !pos in
      while !j < n && is_term_char query.[!j] do
        incr j
      done;
      Some (String.sub query !pos (!j - !pos))
    else None
  in
  let consume_word word =
    skip_ws ();
    pos := !pos + String.length word
  in
  (* the next non-whitespace character at or after [from] *)
  let peek_after_ws from =
    let j = ref from in
    while
      !j < n
      && (query.[!j] = ' ' || query.[!j] = '\t'
          || query.[!j] = '\n' || query.[!j] = '\r')
    do
      incr j
    done;
    if !j < n then Some query.[!j] else None
  in
  let make_leaf columns anchor kind =
    incr leaf_count;
    if !leaf_count > 128 then
      error "Invalid FTS query in duck search: too many terms (limit 128)";
    {
      fl_id = !leaf_count;
      fl_columns = columns;
      fl_anchor = anchor;
      fl_kind = kind;
    }
  in
  let leaf_of_word columns anchor word prefix =
    match scan_tokens word with
    | [] ->
        error "Invalid FTS query in duck search: empty term %S" word
    | [ token ] ->
        make_leaf columns anchor
          (if prefix then Fts_prefix token else Fts_term token)
    | tokens ->
        (* a bareword the tokenizer splits (alpha_beta) is a
           phrase in FTS5; a trailing [*] is ignored there *)
        make_leaf columns anchor (Fts_phrase tokens)
  in
  (* [pos] is just past [word]; consume a trailing prefix [*] *)
  let read_prefix () =
    match peek () with
    | Some '*' ->
        incr pos;
        (match peek () with
        | Some c when is_term_char c ->
            error
              "Unsupported FTS query syntax in duck search: \
               prefix * must end the term"
        | _ -> ());
        true
    | _ -> false
  in
  let leaf_of_bare_word columns anchor word =
    if word = "AND" || word = "OR" then
      error
        "Invalid FTS query in duck search: unexpected operator %s" word
    else if word = "NOT" then
      error
        "Unsupported FTS query syntax in duck search: unary NOT \
         (NOT is a binary operator, as in FTS5)"
    else if
      String.lowercase_ascii word = "near"
      && peek_after_ws !pos = Some '('
    then
      (* [NEAR(...)] is parsed by the caller; a lowercase or
         mixed-case [near(] is an FTS5 syntax error *)
      error
        "Unsupported FTS query syntax in duck search: NEAR must \
         be uppercase"
    else leaf_of_word columns anchor word (read_prefix ())
  in
  let parse_phrase columns anchor =
    (* [pos] is at the opening quote; a [^] inside the quotes
       is an ordinary separator in FTS5, and [scan_tokens]
       already treats it so *)
    incr pos;
    let start = !pos in
    let rec find_close i =
      if i >= n then
        error "Invalid FTS query in duck search: unterminated phrase"
      else if query.[i] = '"' then i
      else find_close (i + 1)
    in
    let close = find_close start in
    let content = String.sub query start (close - start) in
    pos := close + 1;
    (match peek () with
    | Some '"' ->
        error
          "Unsupported FTS query syntax in duck search: escaped \
           quotes in phrases are not supported"
    | Some '*' ->
        error
          "Unsupported FTS query syntax in duck search: prefix * \
           after a phrase is not supported"
    | _ -> ());
    match scan_tokens content with
    | [] -> error "Invalid FTS query in duck search: empty phrase"
    | [ token ] -> make_leaf columns anchor (Fts_term token)
    | tokens -> make_leaf columns anchor (Fts_phrase tokens)
  in
  let check_column word =
    let column = String.lowercase_ascii word in
    if not (List.mem column fts_columns) then
      error
        "Invalid FTS query in duck search: no such column: \
         %s (columns are title, summary, user_text, \
         assistant_text)"
        word;
    column
  in
  (* a column filter inside a group intersects with the
     enclosing columns (phase 61, probed: [title:(summary:x)]
     matches nothing) *)
  let intersect columns cols =
    match columns with
    | None -> Some cols
    | Some enclosing ->
        Some (List.filter (fun c -> List.mem c cols) enclosing)
  in
  (* [^] body: a term, prefix or phrase at the column start *)
  let rec parse_anchor columns =
    (* [pos] is at [^] *)
    incr pos;
    skip_ws ();
    match peek () with
    | Some '"' -> Fts_leaf (parse_phrase columns true)
    | Some c when is_term_char c ->
        let word = read_word () in
        if word = "NEAR" && peek_after_ws !pos = Some '(' then
          error
            "Unsupported FTS query syntax in duck search: ^ \
             cannot anchor a NEAR group"
        else Fts_leaf (leaf_of_bare_word columns true word)
    | Some c ->
        error
          "Unsupported FTS query syntax in duck search: \
           unexpected character '%c' after ^"
          c
    | None ->
        error "Invalid FTS query in duck search: missing term after ^"
  and parse_near columns =
    (* [pos] is just past [NEAR]; the caller saw the [(] *)
    skip_ws ();
    incr pos;
    let operands = ref [] in
    let distance = ref 10 in
    let continue = ref true in
    while !continue do
      skip_ws ();
      match peek () with
      | Some ')' ->
          if !operands = [] then
            error
              "Invalid FTS query in duck search: NEAR group is \
               empty";
          incr pos;
          continue := false
      | Some ',' ->
          if !operands = [] then
            error
              "Invalid FTS query in duck search: NEAR distance \
               before any term";
          incr pos;
          skip_ws ();
          let start = !pos in
          while
            !pos < n && query.[!pos] >= '0' && query.[!pos] <= '9'
          do
            incr pos
          done;
          if !pos = start then
            error
              "Invalid FTS query in duck search: NEAR distance \
               must be a non-negative integer";
          let digits = String.sub query start (!pos - start) in
          if String.length digits > 7 then
            error
              "Unsupported FTS query syntax in duck search: \
               NEAR distance over 1000000";
          distance := int_of_string digits;
          if !distance > 1000000 then
            error
              "Unsupported FTS query syntax in duck search: \
               NEAR distance over 1000000";
          skip_ws ();
          (match peek () with
          | Some ')' -> incr pos
          | _ ->
              error
                "Invalid FTS query in duck search: expected ) \
                 after NEAR distance");
          continue := false
      | Some '"' ->
          operands := parse_phrase columns false :: !operands
      | Some c when is_term_char c ->
          let word = read_word () in
          if List.mem word [ "AND"; "OR"; "NOT" ] then
            error
              "Invalid FTS query in duck search: operator %s \
               inside NEAR group"
              word
          else if word = "NEAR" && peek_after_ws !pos = Some '('
          then
            error
              "Unsupported FTS query syntax in duck search: \
               nested NEAR group"
          else if peek_after_ws !pos = Some ':' then
            error
              "Unsupported FTS query syntax in duck search: \
               column filter inside NEAR group"
          else
            operands :=
              leaf_of_bare_word columns false word :: !operands
      | Some c ->
          error
            "Unsupported FTS query syntax in duck search: \
             unexpected character '%c' in NEAR group"
            c
      | None ->
          error
            "Invalid FTS query in duck search: unterminated \
             NEAR group"
    done;
    let operands = List.rev !operands in
    if List.length operands > 16 then
      error
        "Unsupported FTS query syntax in duck search: NEAR \
         group over 16 terms";
    Fts_near (!distance, operands)
  (* body of a column filter / set: [columns] already
     intersected with the enclosing context *)
  and parse_column_body columns depth =
    skip_ws ();
    match peek () with
    | Some '"' -> Fts_leaf (parse_phrase columns false)
    | Some '^' -> parse_anchor columns
    | Some '(' ->
        incr pos;
        let expr = parse_or columns (depth + 1) in
        skip_ws ();
        (match peek () with
        | Some ')' -> incr pos
        | _ ->
            error
              "Invalid FTS query in duck search: unbalanced \
               parentheses");
        expr
    | Some '{' -> parse_column_set columns depth
    | Some c when is_term_char c ->
        let word = read_word () in
        let after_word = !pos in
        skip_ws ();
        if peek () = Some ':' then begin
          let column = check_column word in
          incr pos;
          parse_column_body (intersect columns [ column ]) depth
        end
        else if word = "NEAR" && peek () = Some '(' then
          parse_near columns
        else begin
          pos := after_word;
          Fts_leaf (leaf_of_bare_word columns false word)
        end
    | Some c ->
        error
          "Unsupported FTS query syntax in duck search: \
           unexpected character '%c'"
          c
    | None ->
        error
          "Invalid FTS query in duck search: missing term after \
           column filter"
  and parse_column_set columns depth =
    (* [pos] is at [{] *)
    incr pos;
    let cols = ref [] in
    let continue = ref true in
    while !continue do
      skip_ws ();
      match peek () with
      | Some '}' ->
          if !cols = [] then
            error
              "Invalid FTS query in duck search: empty column set";
          incr pos;
          continue := false
      | Some c when is_term_char c ->
          let column = check_column (read_word ()) in
          if not (List.mem column !cols) then
            cols := !cols @ [ column ]
      | Some c ->
          error
            "Unsupported FTS query syntax in duck search: \
             unexpected character '%c' in column set"
            c
      | None ->
          error
            "Invalid FTS query in duck search: unterminated \
             column set"
    done;
    skip_ws ();
    (match peek () with
    | Some ':' -> incr pos
    | _ ->
        error
          "Invalid FTS query in duck search: column set must \
           be followed by :");
    parse_column_body (intersect columns !cols) depth
  and parse_or columns depth =
    let left = ref (parse_and columns depth) in
    while peek_word () = Some "OR" do
      consume_word "OR";
      left := Fts_or (!left, parse_and columns depth)
    done;
    !left
  and parse_and columns depth =
    let left = ref (parse_not columns depth) in
    let continue = ref true in
    while !continue do
      match peek_word () with
      | Some "AND" ->
          consume_word "AND";
          left := Fts_and (!left, parse_not columns depth)
      | Some "OR" -> continue := false
      | _ -> (
          skip_ws ();
          match peek () with
          | Some c
            when is_term_char c || c = '"' || c = '(' || c = '{'
                 || c = '^' ->
              (* implicit AND between adjacent primaries *)
              left := Fts_and (!left, parse_not columns depth)
          | _ -> continue := false)
    done;
    !left
  and parse_not columns depth =
    let left = ref (parse_primary columns depth) in
    while peek_word () = Some "NOT" do
      consume_word "NOT";
      left := Fts_not (!left, parse_primary columns depth)
    done;
    !left
  and parse_primary columns depth =
    if depth > 32 then
      error
        "Invalid FTS query in duck search: parentheses nested \
         too deeply (limit 32)";
    skip_ws ();
    match peek () with
    | Some '(' ->
        incr pos;
        let expr = parse_or columns (depth + 1) in
        skip_ws ();
        (match peek () with
        | Some ')' -> incr pos
        | _ ->
            error
              "Invalid FTS query in duck search: unbalanced \
               parentheses");
        expr
    | Some '"' -> Fts_leaf (parse_phrase columns false)
    | Some '{' -> parse_column_set columns depth
    | Some '^' -> parse_anchor columns
    | Some c when is_term_char c ->
        let word = read_word () in
        let after_word = !pos in
        skip_ws ();
        if peek () = Some ':' then begin
          let column = check_column word in
          incr pos;
          parse_column_body (intersect columns [ column ]) depth
        end
        else if word = "NEAR" && peek () = Some '(' then
          parse_near columns
        else begin
          pos := after_word;
          Fts_leaf (leaf_of_bare_word columns false word)
        end
    | Some c ->
        error
          "Unsupported FTS query syntax in duck search: \
           unexpected character '%c'"
          c
    | None ->
        error "Invalid FTS query in duck search: unexpected end of query"
  in
  try
    let expr = parse_or None 0 in
    skip_ws ();
    if !pos < n then
      error
        "Unsupported FTS query syntax in duck search: unexpected \
         character '%c'"
        query.[!pos];
    Ok expr
  with Fts_query_error message -> Error message

let fts_leaves expr =
  let rec go acc = function
    | Fts_leaf leaf -> leaf :: acc
    | Fts_and (a, b) | Fts_or (a, b) | Fts_not (a, b) -> go (go acc a) b
    | Fts_near (_, operands) ->
        List.fold_left (fun acc leaf -> leaf :: acc) acc operands
  in
  List.rev (go [] expr)

(* NEAR groups in an expression, keyed by first operand id *)
let fts_nears expr =
  let rec go acc = function
    | Fts_leaf _ -> acc
    | Fts_and (a, b) | Fts_or (a, b) | Fts_not (a, b) -> go (go acc a) b
    | Fts_near (distance, operands) -> (distance, operands) :: acc
  in
  go [] expr

let fts_positive_terms expr =
  let add_leaf acc leaf =
    let tokens =
      match leaf.fl_kind with
      | Fts_term token | Fts_prefix token -> [ token ]
      | Fts_phrase tokens -> tokens
    in
    List.fold_left
      (fun acc token ->
        if List.mem token acc then acc else token :: acc)
      acc tokens
  in
  let rec go acc = function
    | Fts_leaf leaf -> add_leaf acc leaf
    | Fts_and (a, b) | Fts_or (a, b) -> go (go acc a) b
    | Fts_not (a, _) -> go acc a
    | Fts_near (_, operands) -> List.fold_left add_leaf acc operands
  in
  List.sort
    (fun a b -> compare (String.length b) (String.length a))
    (go [] expr)

let fts_column_matches columns doc_type =
  match columns with
  | None -> true
  | Some cols ->
      let column =
        match doc_type with
        | "title" -> "title"
        | "compaction" -> "summary"
        | "user" -> "user_text"
        | "assistant" -> "assistant_text"
        | other -> other
      in
      List.mem column cols

(* Occurrence intervals [(start, end)] of one leaf in one doc:
   term hits, prefix hits (query term stemmed first, then
   prefix against stemmed doc tokens), or adjacent phrase
   instances (overlapping counts); an anchored leaf keeps
   only the initial occurrence.  Sorted by start. *)
let fts_leaf_intervals leaf doc_type tokens =
  if not (fts_column_matches leaf.fl_columns doc_type) then []
  else
    let intervals =
      match leaf.fl_kind with
      | Fts_term term ->
          List.filter_map
            (fun (i, token) ->
              if token_matches token term then Some (i, i) else None)
            (List.mapi (fun i token -> (i, token)) tokens)
      | Fts_prefix term ->
          let base =
            if ascii_alpha term then porter_stem term else term
          in
          List.filter_map
            (fun (i, token) ->
              let stemmed =
                if ascii_alpha token then porter_stem token else token
              in
              if
                String.length stemmed >= String.length base
                && String.sub stemmed 0 (String.length base) = base
              then Some (i, i)
              else None)
            (List.mapi (fun i token -> (i, token)) tokens)
      | Fts_phrase phrase ->
          let tokens = Array.of_list tokens in
          let phrase = Array.of_list phrase in
          let acc = ref [] in
          for i = 0 to Array.length tokens - Array.length phrase do
            let rec matches j =
              j >= Array.length phrase
              || (token_matches tokens.(i + j) phrase.(j)
                  && matches (j + 1))
            in
            if matches 0 then
              acc := (i, i + Array.length phrase - 1) :: !acc
          done;
          List.rev !acc
    in
    if leaf.fl_anchor then
      List.filter (fun (start, _) -> start = 0) intervals
    else intervals

let fts_leaf_count leaf doc_type tokens =
  List.length (fts_leaf_intervals leaf doc_type tokens)

(* NEAR participation (phase 61, probed against FTS5): a
   selection of one interval per operand (the same occurrence
   may serve several operands) is within distance when
   [max start - min end - 1 <= distance] -- tokens strictly
   between the extreme intervals, intermediate operands'
   tokens included.  An occurrence participates when some
   within-distance selection includes it; FTS5 bm25 counts
   exactly those occurrences as the operand's tf, with the
   operand's own df.  Returns [(matched, participating tf per
   operand)].

   Algorithm: anchor on an interval [a] as the selection's
   minimum-end interval; then every operand needs an interval
   with [end >= a.end] and [start <= a.end + 1 + distance]
   (per operand the interval length is fixed, so that is a
   start range), and every interval in that range for its
   operand participates through this anchor. *)
let fts_near_participation distance operand_intervals =
  let operands = Array.of_list operand_intervals in
  let k = Array.length operands in
  let starts =
    Array.map
      (fun intervals -> Array.of_list (List.map fst intervals))
      operands
  in
  let lengths =
    Array.map
      (function
        | (start, end_) :: _ -> end_ - start + 1
        | [] -> 1)
      operands
  in
  let participating =
    Array.map (fun intervals -> Array.make (List.length intervals) false)
      operands
  in
  (* first index in sorted [arr] with value >= [value] *)
  let lower_bound arr value =
    let lo = ref 0 and hi = ref (Array.length arr) in
    while !lo < !hi do
      let mid = (!lo + !hi) / 2 in
      if arr.(mid) < value then lo := mid + 1 else hi := mid
    done;
    !lo
  in
  let matched = ref false in
  Array.iteri
    (fun _anchor_operand intervals ->
      List.iter
        (fun (_a_start, a_end) ->
          let right = a_end + 1 + distance in
          let ranges =
            Array.mapi
              (fun j _ ->
                let lo = lower_bound starts.(j) (a_end - lengths.(j) + 1) in
                let hi = lower_bound starts.(j) (right + 1) in
                (lo, hi))
              operands
          in
          if Array.for_all (fun (lo, hi) -> hi > lo) ranges then begin
            matched := true;
            Array.iteri
              (fun j (lo, hi) ->
                for i = lo to hi - 1 do
                  participating.(j).(i) <- true
                done)
              ranges
          end)
        intervals)
    operands;
  ignore k;
  ( !matched,
    Array.to_list
      (Array.map
         (fun flags ->
           Array.fold_left (fun n flag -> if flag then n + 1 else n) 0 flags)
         participating) )

type duck_doc = {
  dd_session : duck_session;
  dd_source : string;
  dd_type : string;
  dd_time : int64;
  dd_text : string;
  dd_weight : float;
}

let duck_docs duck sessions =
  let by_id =
    List.map (fun session -> (session.ds_id, session)) sessions
  in
  let title_docs =
    List.filter_map
      (fun session ->
        match session.ds_title with
        | Some title when trim_query title <> "" ->
            Some
              {
                dd_session = session;
                dd_source = session.ds_id;
                dd_type = "title";
                dd_time = session.ds_created;
                dd_text =
                  (if String.length title > max_text then
                     String.sub title 0 max_text
                   else title);
                dd_weight = 3.0;
              }
        | _ -> None)
      sessions
  in
  (* phase 17: assistant text lives in session_part rows
     (envelope content: []), pre-phase-17 rows inline; mirror
     the FTS source view order -- part rows in ordinal order
     first, then inline content *)
  let part_texts = Hashtbl.create 64 in
  Duck_db.session_part_list duck
  |> List.iter (fun p ->
         if p.Duck_db.sp_type = "text" then
           match Json.parse p.sp_data with
           | Ok json -> (
               match Json.find "text" json with
               | Some (Json.String text) when trim_query text <> "" ->
                   let cur =
                     Option.value
                       (Hashtbl.find_opt part_texts p.sp_message_id)
                       ~default:[]
                   in
                   Hashtbl.replace part_texts p.sp_message_id
                     (text :: cur)
               | _ -> ())
           | Error _ -> ());
  let message_docs =
    Duck_db.session_message_all duck
    |> List.filter_map (fun (row : Duck_db.session_message_row) ->
           match List.assoc_opt row.sm_session_id by_id with
           | None -> None
           | Some session ->
               if not (List.mem row.sm_type [ "user"; "assistant"; "compaction" ])
               then None
               else
                 let finished =
                   row.sm_type <> "assistant"
                   ||
                   match Json.parse row.sm_data with
                   | Ok json -> (
                       match Json.find "time" json with
                       | Some time -> Json.find "completed" time <> None
                       | None -> false)
                   | Error _ -> false
                 in
                 if not finished then None
                 else
                   let inline =
                     extract_indexed_text row.sm_type row.sm_data
                   in
                   let text =
                     if row.sm_type <> "assistant" then inline
                     else
                       let parts =
                         List.rev
                           (Option.value
                              (Hashtbl.find_opt part_texts row.sm_id)
                              ~default:[])
                       in
                       let joined =
                         String.concat "\n\n"
                           (parts
                           @ if inline = "" then [] else [ inline ])
                       in
                       if String.length joined > max_text then
                         String.sub joined 0 max_text
                       else joined
                   in
                   if trim_query text = "" then None
                   else
                     Some
                       {
                         dd_session = session;
                         dd_source = row.sm_id;
                         dd_type = row.sm_type;
                         dd_time = row.sm_created;
                         dd_text = text;
                         dd_weight =
                           (match row.sm_type with
                           | "compaction" -> 2.0
                           | "user" -> 1.5
                           | _ -> 1.0);
                       })
  in
  title_docs @ message_docs

(* Sort, truncate, group and render scored duck docs; shared by
   the scan and the index so ordering and grouping cannot drift.
   The final tiebreak (title before message) only fires when
   score, updated and source all tie -- a message whose id
   equals a session id -- where the scan's corpus order (titles
   first) already puts the title first. *)
let render_duck_results raw limit snippet_terms backend =
  let scored =
    raw
    |> List.stable_sort (fun (a, da) (b, db_) ->
           match compare b a with
           | 0 -> (
               match
                 compare db_.dd_session.ds_updated
                   da.dd_session.ds_updated
               with
               | 0 -> (
                   match compare da.dd_source db_.dd_source with
                   | 0 ->
                       compare (da.dd_type <> "title")
                         (db_.dd_type <> "title")
                   | order -> order)
               | order -> order)
           | order -> order)
    (* same hit truncation as the sqlite MATCH query *)
    |> List.filteri (fun i _ -> i < min 400 (max 100 (limit * 20)))
  in
  (* Group by session in score order, at most [limit]
     sessions and [max_matches_per_session] docs each. *)
  let grouped = ref [] in
  List.iter
    (fun (_, doc) ->
      match List.assoc_opt doc.dd_session.ds_id !grouped with
      | Some docs ->
          if
            List.length !docs < max_matches_per_session
            && not
                 (List.exists
                    (fun d -> d.dd_source = doc.dd_source)
                    !docs)
          then docs := !docs @ [ doc ]
      | None ->
          if List.length !grouped < limit then
            grouped :=
              !grouped @ [ (doc.dd_session.ds_id, ref [ doc ]) ])
    scored;
  let results =
    List.map
      (fun (_, docs) ->
        let session = (List.hd !docs).dd_session in
        let matches =
          List.map
            (fun doc ->
              Json.Object
                ((if doc.dd_type = "title" then []
                  else [ ("messageID", Json.String doc.dd_source) ])
                @ [
                    ("type", Json.String doc.dd_type);
                    ("time", Json.String (format_time doc.dd_time));
                    ( "snippet",
                      Json.String
                        (make_snippet doc.dd_text snippet_terms) );
                  ]))
            !docs
        in
        match duck_summary session with
        | Json.Object fields ->
            Json.Object (fields @ [ ("matches", Json.Array matches) ])
        | other -> other)
      !grouped
  in
  Ok
    (Json.Object
       [
         ("results", Json.Array results);
         ("searchBackend", Json.String backend);
       ])

(* --- duck inverted index (phase 23) ---

   Choice: in-memory index, built lazily on the first duck FTS
   query in this process and maintained incrementally from
   Duck_db's bounded change feed for session_v2 /
   session_message / session_part; not persisted in the duck
   file.  Rationale: the duck file format and its schema
   version story stay untouched (no migration, no rollback
   surface, an index can always be rebuilt from the rows),
   and the first query pays one corpus tokenization instead
   of every query paying it.  Invalidation: the cache is
   keyed on the physical Duck_db.db value, so a reload from
   disk (another process wrote the file) is a new value and
   rebuilds; if the change feed's retained window is outrun
   (over 16384 changes / 16 MiB since the last query),
   [changes_since] refuses and the index rebuilds whole.
   Removed/replaced docs are tombstoned in the postings
   (filtered at query time) and the postings are rebuilt
   from the retained raw rows once tombstones outnumber live
   docs past 1024, so update cost stays O(changed doc).

   Postings: stem key -> (doc, position) list in an ordered
   map, where the stem key is the Porter stem for ASCII-alpha
   tokens and the token itself otherwise (exactly the form
   phase-22 prefix matching compares against, so a prefix
   leaf is a map range); plus light-stem key -> positions,
   where the light key is the double [stem_prefix] the
   non-ASCII branch of [token_matches] compares.  A term leaf
   unions the stem bucket (ASCII terms: the Porter branch)
   and the light bucket (exact and light branches: an exact
   token always shares the term's light key) and verifies
   each candidate position with [token_matches] itself, so
   term semantics are phase 22's by construction, not by a
   re-derivation.  A phrase leaf anchors on its rarest token
   bucket and verifies adjacency in the doc's token array.
   df/idf, tf, column filters, boolean evaluation, grouping
   and truncation are the phase-20/22 formulas over the same
   doc set the scan derives ([duck_docs]); the raw session /
   message / part rows are retained so a changed doc is
   re-derived exactly as the scan would derive it, including
   part-row text, finished-assistant gating, and message
   docs appearing/disappearing with their session row.

   Duplicate session or message ids (only reachable through
   unchecked inserts or a hand-built file; the checked
   writers enforce uniqueness) make doc identity ambiguous,
   so the index marks itself duplicate and queries fall back
   to the scan, labelled duck-scan-degraded, until a
   delete/replace change triggers a rebuild that may clear
   it.  OPENCODE_DUCK_FTS=scan forces the scan path (the
   differential/performance comparison and an escape hatch).
   Memory: token arrays (interned), postings, doc texts and
   the raw rows are held per cached duck db (at most 4);
   that is the trade for not persisting the index. *)

module StringMap = Map.Make (String)

type idx_doc = {
  xd_session_id : string;
  xd_source : string;
  xd_type : string;
  xd_time : int64;
  xd_text : string;
  xd_weight : float;
  xd_tokens : string array;
}

type duck_index = {
  ix_sessions : (string, duck_session) Hashtbl.t;
  ix_messages : (string, Duck_db.session_message_row) Hashtbl.t;
  ix_messages_by_session : (string, string list ref) Hashtbl.t;
  ix_parts :
    (string, (int * Duck_db.session_part_row) list ref) Hashtbl.t;
  mutable ix_part_seq : int;
  ix_docs : (int, idx_doc) Hashtbl.t;
  ix_title_uid : (string, int) Hashtbl.t;
  ix_message_uid : (string, int) Hashtbl.t;
  mutable ix_stem : (int * int) list StringMap.t;
  ix_light : (string, (int * int) list) Hashtbl.t;
  ix_intern : (string, string) Hashtbl.t;
  ix_token_keys : (string, string * string) Hashtbl.t;
  mutable ix_next_uid : int;
  mutable ix_live : int;
  mutable ix_token_sum : int;
  mutable ix_dead : int;
  mutable ix_duplicate : bool;
  mutable ix_last_seq : int;
}

let idx_light_key token = stem_prefix (stem_prefix token)

let idx_token_keys index token =
  match Hashtbl.find_opt index.ix_token_keys token with
  | Some keys -> keys
  | None ->
      let stem =
        if ascii_alpha token then porter_stem token else token
      in
      let keys = (stem, idx_light_key token) in
      Hashtbl.replace index.ix_token_keys token keys;
      keys

let idx_intern index token =
  match Hashtbl.find_opt index.ix_intern token with
  | Some interned -> interned
  | None ->
      Hashtbl.replace index.ix_intern token token;
      token

let idx_add_doc index ~session_id ~source ~type_ ~time ~text ~weight =
  let uid = index.ix_next_uid in
  index.ix_next_uid <- uid + 1;
  let tokens =
    Array.of_list (List.map (idx_intern index) (scan_tokens text))
  in
  let doc =
    {
      xd_session_id = session_id;
      xd_source = source;
      xd_type = type_;
      xd_time = time;
      xd_text = text;
      xd_weight = weight;
      xd_tokens = tokens;
    }
  in
  Hashtbl.replace index.ix_docs uid doc;
  index.ix_live <- index.ix_live + 1;
  index.ix_token_sum <- index.ix_token_sum + Array.length tokens;
  Array.iteri
    (fun pos token ->
      let stem, light = idx_token_keys index token in
      let stem_positions =
        Option.value (StringMap.find_opt stem index.ix_stem)
          ~default:[]
      in
      index.ix_stem <-
        StringMap.add stem ((uid, pos) :: stem_positions) index.ix_stem;
      let light_positions =
        Option.value (Hashtbl.find_opt index.ix_light light)
          ~default:[]
      in
      Hashtbl.replace index.ix_light light ((uid, pos) :: light_positions))
    tokens;
  uid

let idx_remove_doc index uid =
  match Hashtbl.find_opt index.ix_docs uid with
  | None -> ()
  | Some doc ->
      Hashtbl.remove index.ix_docs uid;
      index.ix_live <- index.ix_live - 1;
      index.ix_token_sum <-
        index.ix_token_sum - Array.length doc.xd_tokens;
      index.ix_dead <- index.ix_dead + 1

(* Doc derivation, mirroring [duck_docs] for one title / one
   message so incremental refresh and the scan agree. *)
let idx_refresh_title index session_id =
  (match Hashtbl.find_opt index.ix_title_uid session_id with
   | Some uid ->
       idx_remove_doc index uid;
       Hashtbl.remove index.ix_title_uid session_id
   | None -> ());
  match Hashtbl.find_opt index.ix_sessions session_id with
  | Some session -> (
      match session.ds_title with
      | Some title when trim_query title <> "" ->
          let text =
            if String.length title > max_text then
              String.sub title 0 max_text
            else title
          in
          let uid =
            idx_add_doc index ~session_id ~source:session_id
              ~type_:"title" ~time:session.ds_created ~text
              ~weight:3.0
          in
          Hashtbl.replace index.ix_title_uid session_id uid
      | _ -> ())
  | None -> ()

let idx_message_text index (row : Duck_db.session_message_row) =
  let finished =
    row.sm_type <> "assistant"
    ||
    match Json.parse row.sm_data with
    | Ok json -> (
        match Json.find "time" json with
        | Some time -> Json.find "completed" time <> None
        | None -> false)
    | Error _ -> false
  in
  if not finished then None
  else
    let inline = extract_indexed_text row.sm_type row.sm_data in
    let text =
      if row.sm_type <> "assistant" then inline
      else
        let parts =
          match Hashtbl.find_opt index.ix_parts row.sm_id with
          | None -> []
          | Some entries ->
              List.filter_map
                (fun (_, (p : Duck_db.session_part_row)) ->
                  if p.sp_type <> "text" then None
                  else
                    match Json.parse p.sp_data with
                    | Ok json -> (
                        match Json.find "text" json with
                        | Some (Json.String text)
                          when trim_query text <> "" ->
                            Some text
                        | _ -> None)
                    | Error _ -> None)
                !entries
        in
        let joined =
          String.concat "\n\n"
            (parts @ if inline = "" then [] else [ inline ])
        in
        if String.length joined > max_text then
          String.sub joined 0 max_text
        else joined
    in
    if trim_query text = "" then None else Some text

let idx_refresh_message index message_id =
  (match Hashtbl.find_opt index.ix_message_uid message_id with
   | Some uid ->
       idx_remove_doc index uid;
       Hashtbl.remove index.ix_message_uid message_id
   | None -> ());
  match Hashtbl.find_opt index.ix_messages message_id with
  | Some row
    when List.mem row.sm_type [ "user"; "assistant"; "compaction" ]
         && Hashtbl.mem index.ix_sessions row.sm_session_id -> (
      match idx_message_text index row with
      | Some text ->
          let uid =
            idx_add_doc index ~session_id:row.sm_session_id
              ~source:row.sm_id ~type_:row.sm_type
              ~time:row.sm_created ~text
              ~weight:
                (match row.sm_type with
                 | "compaction" -> 2.0
                 | "user" -> 1.5
                 | _ -> 1.0)
          in
          Hashtbl.replace index.ix_message_uid message_id uid
      | None -> ())
  | _ -> ()

let idx_rebuild_postings index =
  Hashtbl.clear index.ix_docs;
  Hashtbl.clear index.ix_title_uid;
  Hashtbl.clear index.ix_message_uid;
  Hashtbl.clear index.ix_light;
  index.ix_stem <- StringMap.empty;
  index.ix_live <- 0;
  index.ix_token_sum <- 0;
  index.ix_dead <- 0;
  Hashtbl.iter
    (fun session_id _ -> idx_refresh_title index session_id)
    index.ix_sessions;
  Hashtbl.iter
    (fun message_id _ -> idx_refresh_message index message_id)
    index.ix_messages

let idx_messages_of_session index session_id =
  match Hashtbl.find_opt index.ix_messages_by_session session_id with
  | Some ids -> !ids
  | None -> []

let idx_link_message index session_id message_id =
  let ids =
    match Hashtbl.find_opt index.ix_messages_by_session session_id with
    | Some ids -> ids
    | None ->
        let ids = ref [] in
        Hashtbl.replace index.ix_messages_by_session session_id ids;
        ids
  in
  if not (List.mem message_id !ids) then ids := message_id :: !ids

let idx_unlink_message index session_id message_id =
  match Hashtbl.find_opt index.ix_messages_by_session session_id with
  | Some ids ->
      ids := List.filter (fun id -> id <> message_id) !ids
  | None -> ()

(* Parts per message stay in the scan's order: session_part_list
   sorts by (session_id, message_id, ordinal), stable, so one
   message's parts are (session_id, ordinal, arrival) order. *)
let idx_add_part index ~append (row : Duck_db.session_part_row) =
  let seq = index.ix_part_seq in
  index.ix_part_seq <- seq + 1;
  let entries =
    match Hashtbl.find_opt index.ix_parts row.sp_message_id with
    | Some entries -> entries
    | None ->
        let entries = ref [] in
        Hashtbl.replace index.ix_parts row.sp_message_id entries;
        entries
  in
  if append then entries := !entries @ [ (seq, row) ]
  else
    let key (s, (p : Duck_db.session_part_row)) =
      (p.sp_session_id, p.sp_ordinal, s)
    in
    let rec insert = function
      | [] -> [ (seq, row) ]
      | ((_, _) as head) :: rest ->
          if key (seq, row) < key head then (seq, row) :: head :: rest
          else head :: insert rest
    in
    entries := insert !entries

let idx_remove_part index (row : Duck_db.session_part_row) =
  match Hashtbl.find_opt index.ix_parts row.sp_message_id with
  | None -> ()
  | Some entries ->
      let rec drop = function
        | [] -> []
        | ((_, p) as head) :: rest ->
            if p = row then rest else head :: drop rest
      in
      entries := drop !entries

let idx_empty () =
  {
    ix_sessions = Hashtbl.create 64;
    ix_messages = Hashtbl.create 64;
    ix_messages_by_session = Hashtbl.create 64;
    ix_parts = Hashtbl.create 64;
    ix_part_seq = 0;
    ix_docs = Hashtbl.create 64;
    ix_title_uid = Hashtbl.create 64;
    ix_message_uid = Hashtbl.create 64;
    ix_stem = StringMap.empty;
    ix_light = Hashtbl.create 64;
    ix_intern = Hashtbl.create 64;
    ix_token_keys = Hashtbl.create 64;
    ix_next_uid = 0;
    ix_live = 0;
    ix_token_sum = 0;
    ix_dead = 0;
    ix_duplicate = false;
    ix_last_seq = 0;
  }

let idx_build duck =
  let index = idx_empty () in
  List.iter
    (fun session ->
      if Hashtbl.mem index.ix_sessions session.ds_id then
        index.ix_duplicate <- true
      else Hashtbl.replace index.ix_sessions session.ds_id session)
    (duck_sessions duck);
  List.iter
    (fun (row : Duck_db.session_message_row) ->
      if Hashtbl.mem index.ix_messages row.sm_id then
        index.ix_duplicate <- true
      else begin
        Hashtbl.replace index.ix_messages row.sm_id row;
        idx_link_message index row.sm_session_id row.sm_id
      end)
    (Duck_db.session_message_all duck);
  List.iter
    (fun row -> idx_add_part index ~append:true row)
    (Duck_db.session_part_list duck);
  idx_rebuild_postings index;
  index.ix_last_seq <- Duck_db.change_seq duck;
  index

let idx_apply_change index pending_parts (change : Duck_db.change) =
  match change.ch_table with
  | "session_v2" -> (
      let old_session =
        Option.bind change.ch_old duck_session_of_cells
      in
      let new_session =
        Option.bind change.ch_new duck_session_of_cells
      in
      match (old_session, new_session) with
      | Some old_s, Some new_s when old_s.ds_id = new_s.ds_id ->
          Hashtbl.replace index.ix_sessions new_s.ds_id new_s;
          (* a touch (time_updated only) leaves the title doc
             as is; session metadata is resolved through the
             map at query time *)
          if old_s.ds_title <> new_s.ds_title
             || old_s.ds_created <> new_s.ds_created
          then idx_refresh_title index new_s.ds_id
      | _ ->
          (match old_session with
           | Some old_s ->
               Hashtbl.remove index.ix_sessions old_s.ds_id;
               idx_refresh_title index old_s.ds_id;
               List.iter
                 (idx_refresh_message index)
                 (idx_messages_of_session index old_s.ds_id)
           | None -> ());
          match new_session with
          | Some new_s ->
              if Hashtbl.mem index.ix_sessions new_s.ds_id then
                index.ix_duplicate <- true
              else
                Hashtbl.replace index.ix_sessions new_s.ds_id new_s;
              idx_refresh_title index new_s.ds_id;
              List.iter
                (idx_refresh_message index)
                (idx_messages_of_session index new_s.ds_id)
          | None -> ())
  | "session_message" -> (
      let old_row =
        Option.bind change.ch_old Duck_db.session_message_row_of_cells
      in
      let new_row =
        Option.bind change.ch_new Duck_db.session_message_row_of_cells
      in
      (match old_row with
       | Some old_r ->
           idx_unlink_message index old_r.sm_session_id old_r.sm_id;
           (match new_row with
            | Some new_r when new_r.sm_id = old_r.sm_id -> ()
            | _ ->
                Hashtbl.remove index.ix_messages old_r.sm_id;
                idx_refresh_message index old_r.sm_id)
       | None -> ());
      match new_row with
      | Some new_r ->
          let same_id =
            match old_row with
            | Some old_r -> old_r.sm_id = new_r.sm_id
            | None -> false
          in
          if (not same_id) && Hashtbl.mem index.ix_messages new_r.sm_id
          then index.ix_duplicate <- true;
          Hashtbl.replace index.ix_messages new_r.sm_id new_r;
          idx_link_message index new_r.sm_session_id new_r.sm_id;
          let unchanged =
            match old_row with
            | Some old_r ->
                old_r.sm_id = new_r.sm_id
                && old_r.sm_session_id = new_r.sm_session_id
                && old_r.sm_type = new_r.sm_type
                && old_r.sm_created = new_r.sm_created
                && old_r.sm_data = new_r.sm_data
            | None -> false
          in
          if not unchanged then idx_refresh_message index new_r.sm_id
      | None -> ())
  | "session_part" ->
      let old_row =
        Option.bind change.ch_old Duck_db.session_part_row_of_cells
      in
      let new_row =
        Option.bind change.ch_new Duck_db.session_part_row_of_cells
      in
      (match old_row with
       | Some old_r -> idx_remove_part index old_r
       | None -> ());
      (match new_row with
       | Some new_r -> idx_add_part index ~append:false new_r
       | None -> ());
      (* defer the doc refresh to the end of the batch: a
         part replace-all journals one change per part, and
         re-deriving the assistant doc per part is quadratic *)
      List.iter
        (fun row ->
          Option.iter
            (fun (r : Duck_db.session_part_row) ->
              Hashtbl.replace pending_parts r.sp_message_id ())
            row)
        [ old_row; new_row ]
  | _ -> ()

(* At most a few duck dbs are searched in one process; the
   cache is keyed on the physical db value (a reload is a new
   value and rebuilds) and capped so memory stores in tests
   do not accumulate indexes.  Callers hold the per-file
   Duck_backend mutex, so one db's index is only touched by
   one thread at a time; the cache mutex covers the list. *)
let duck_index_cache : (Duck_db.db * duck_index) list ref = ref []
let duck_index_cache_mutex = Mutex.create ()

let get_duck_index duck =
  Mutex.lock duck_index_cache_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock duck_index_cache_mutex)
    (fun () ->
      let replace index =
        duck_index_cache :=
          (duck, index)
          :: List.filter (fun (db, _) -> db != duck) !duck_index_cache;
        let rec take n = function
          | [] -> []
          | _ when n <= 0 -> []
          | head :: rest -> head :: take (n - 1) rest
        in
        duck_index_cache := take 4 !duck_index_cache;
        index
      in
      match
        List.find_opt (fun (db, _) -> db == duck) !duck_index_cache
      with
      | None -> replace (idx_build duck)
      | Some (_, index) -> (
          match Duck_db.changes_since duck index.ix_last_seq with
          | Error () -> replace (idx_build duck)
          | Ok [] -> replace index
          | Ok changes ->
              if
                index.ix_duplicate
                && List.exists
                     (fun (c : Duck_db.change) -> c.ch_old <> None)
                     changes
              then replace (idx_build duck)
              else begin
                let pending_parts = Hashtbl.create 16 in
                List.iter (idx_apply_change index pending_parts) changes;
                Hashtbl.iter
                  (fun message_id () ->
                    idx_refresh_message index message_id)
                  pending_parts;
                index.ix_last_seq <- Duck_db.change_seq duck;
                if index.ix_dead > 1024
                   && index.ix_dead > index.ix_live
                then idx_rebuild_postings index;
                replace index
              end))

let idx_term_positions index term =
  let seen = Hashtbl.create 64 in
  let acc = ref [] in
  let add positions =
    List.iter
      (fun entry ->
        if not (Hashtbl.mem seen entry) then begin
          Hashtbl.replace seen entry ();
          acc := entry :: !acc
        end)
      positions
  in
  (if ascii_alpha term then
     add
       (Option.value
          (StringMap.find_opt (porter_stem term) index.ix_stem)
          ~default:[]));
  add
    (Option.value
       (Hashtbl.find_opt index.ix_light (idx_light_key term))
       ~default:[]);
  !acc

(* occurrence intervals per live doc for one leaf,
   column-filtered and anchor-filtered, sorted by start;
   [length] is the interval length (1, or the phrase length) *)
let idx_intervals_of_positions index columns positions verify length =
  let intervals = Hashtbl.create 64 in
  List.iter
    (fun (uid, pos) ->
      match Hashtbl.find_opt index.ix_docs uid with
      | Some doc
        when fts_column_matches columns doc.xd_type && verify doc pos ->
          let current =
            Option.value (Hashtbl.find_opt intervals uid) ~default:[]
          in
          Hashtbl.replace intervals uid ((pos, pos + length - 1) :: current)
      | _ -> ())
    positions;
  Hashtbl.filter_map_inplace
    (fun _uid list ->
      match List.sort compare list with [] -> None | sorted -> Some sorted)
    intervals;
  intervals

let idx_prefix_positions index base =
  let _, present, greater = StringMap.split base index.ix_stem in
  let from_base =
    match present with
    | Some positions -> StringMap.add base positions greater
    | None -> greater
  in
  let upper =
    let rec go i =
      if i < 0 then None
      else if Char.code base.[i] < 255 then
        Some
          (String.sub base 0 i
          ^ String.make 1 (Char.chr (Char.code base.[i] + 1)))
      else go (i - 1)
    in
    go (String.length base - 1)
  in
  let range =
    match upper with
    | None -> from_base
    | Some upper ->
        let lesser, _, _ = StringMap.split upper from_base in
        lesser
  in
  let acc = ref [] in
  StringMap.iter (fun _ positions -> acc := positions @ !acc) range;
  !acc

(* occurrence intervals per live doc for one leaf; df is the
   size of the result, tf the interval count, as in the
   scan's corpus-wide count.  A phrase leaf's positions are
   phrase starts (the anchor bucket position shifted). *)
let idx_leaf_intervals index (leaf : fts_leaf) =
  let intervals =
    match leaf.fl_kind with
    | Fts_term term ->
        idx_intervals_of_positions index leaf.fl_columns
          (idx_term_positions index term)
          (fun doc pos ->
            (not leaf.fl_anchor || pos = 0)
            && token_matches doc.xd_tokens.(pos) term)
          1
    | Fts_prefix term ->
        let base = if ascii_alpha term then porter_stem term else term in
        idx_intervals_of_positions index leaf.fl_columns
          (idx_prefix_positions index base)
          (fun _ pos -> not leaf.fl_anchor || pos = 0)
          1
    | Fts_phrase phrase ->
        let phrase = Array.of_list phrase in
        let buckets = Array.map (idx_term_positions index) phrase in
        let anchor = ref 0 in
        Array.iteri
          (fun i positions ->
            if List.length positions < List.length buckets.(!anchor) then
              anchor := i)
          buckets;
        let anchor = !anchor in
        let starts =
          List.map (fun (uid, pos) -> (uid, pos - anchor)) buckets.(anchor)
        in
        idx_intervals_of_positions index leaf.fl_columns starts
          (fun doc start ->
            start >= 0
            && (not leaf.fl_anchor || start = 0)
            && start + Array.length phrase <= Array.length doc.xd_tokens
            &&
            let rec matches j =
              j >= Array.length phrase
              || (token_matches doc.xd_tokens.(start + j) phrase.(j)
                  && matches (j + 1))
            in
            matches 0)
          (Array.length phrase)
  in
  intervals

let fts_positive_leaf_ids expr =
  let rec go acc = function
    | Fts_leaf leaf -> leaf.fl_id :: acc
    | Fts_and (a, b) | Fts_or (a, b) -> go (go acc a) b
    | Fts_not (a, _) -> go acc a
    | Fts_near (_, operands) ->
        List.fold_left (fun acc leaf -> leaf.fl_id :: acc) acc operands
  in
  go [] expr


let search_sessions_duck_scan duck input expr terms snippet_terms limit =
            let subagents =
              if input.session_id <> None then true
              else Option.value input.subagents ~default:true
            in
            (* phase 20: bm25 statistics are global over the whole
               index in sqlite, whatever the WHERE filters, so the
               corpus is every session's docs and only scoring is
               restricted to sessions passing the filters *)
            let all_docs = duck_docs duck (duck_sessions duck) in
            let total = max 1 (List.length all_docs) in
            let corpus =
              List.map (fun doc -> (doc, scan_tokens doc.dd_text)) all_docs
            in
            let tokenized =
              List.filter
                (fun (doc, _) ->
                  duck_session_passes input ~subagents doc.dd_session)
                corpus
            in
            let avg_len =
              let sum =
                List.fold_left
                  (fun acc (_, tokens) -> acc + List.length tokens)
                  0 corpus
              in
              max 1.0 (float_of_int sum /. float_of_int total)
            in
            (* FTS5 bm25 idf, floored at 1e-6 (verified against
               sqlite3 3.45: a term in over half the docs scores
               with idf exactly 1e-6, not a negative value) *)
            let idf_of_df df =
              let n = float_of_int df in
              max 1e-6
                (log ((float_of_int total -. n +. 0.5) /. (n +. 0.5)))
            in
            (* FTS5 bm25: column weight multiplies tf before
               saturation, k1 = 1.2, b = 0.75 (score sign flipped:
               sqlite orders ascending, we descending) *)
            let contribution doc len idf tf =
              let tfw = doc.dd_weight *. float_of_int tf in
              idf *. tfw *. 2.2
              /. (tfw
                 +. 1.2
                    *. (0.25 +. 0.75 *. float_of_int len /. avg_len))
            in
            let raw =
                match expr with
                | None ->
                    (* plain query: OR of terms, as the sqlite
                       plain fallback (phase 20) *)
                    let df term =
                      List.fold_left
                        (fun acc (_, tokens) ->
                          if
                            List.exists
                              (fun token -> token_matches token term)
                              tokens
                          then acc + 1
                          else acc)
                        0 corpus
                    in
                    let idf =
                      List.map
                        (fun term -> (term, idf_of_df (df term)))
                        terms
                    in
                    tokenized
                    |> List.filter_map (fun (doc, tokens) ->
                           let len = max 1 (List.length tokens) in
                           let score =
                             List.fold_left
                               (fun acc (term, idf) ->
                                 let tf =
                                   List.fold_left
                                     (fun n token ->
                                       if token_matches token term then
                                         n + 1
                                       else n)
                                     0 tokens
                                 in
                                 if tf = 0 then acc
                                 else
                                   acc +. contribution doc len idf tf)
                               0.0 idf
                           in
                           if score > 0.0 then Some (score, doc)
                           else None)
                | Some expr ->
                    (* phase 22: boolean match over leaves, bm25
                       summed through satisfied subexpressions *)
                    let leaves = fts_leaves expr in
                    let nears = fts_nears expr in
                    let leaf_idf =
                      List.map
                        (fun leaf ->
                          let df =
                            List.fold_left
                              (fun acc (doc, tokens) ->
                                if
                                  fts_leaf_count leaf doc.dd_type
                                    tokens
                                  > 0
                                then acc + 1
                                else acc)
                              0 corpus
                          in
                          (leaf.fl_id, idf_of_df df))
                        leaves
                    in
                    tokenized
                    |> List.filter_map (fun (doc, tokens) ->
                           let len = max 1 (List.length tokens) in
                           let counts =
                             List.map
                               (fun leaf ->
                                 ( leaf.fl_id,
                                   fts_leaf_count leaf doc.dd_type
                                     tokens ))
                               leaves
                           in
                           (* phase 61: NEAR match and
                              participating tf per group,
                              keyed by first operand id *)
                           let near_results =
                             List.map
                               (fun (distance, operands) ->
                                 let matched, tfs =
                                   fts_near_participation distance
                                     (List.map
                                        (fun leaf ->
                                          fts_leaf_intervals leaf
                                            doc.dd_type tokens)
                                        operands)
                                 in
                                 ( (List.hd operands).fl_id,
                                   matched,
                                   List.map2
                                     (fun leaf tf -> (leaf.fl_id, tf))
                                     operands tfs ))
                               nears
                           in
                           let rec eval = function
                             | Fts_leaf leaf ->
                                 let tf =
                                   List.assoc leaf.fl_id counts
                                 in
                                 ( tf > 0,
                                   if tf = 0 then 0.0
                                   else
                                     contribution doc len
                                       (List.assoc leaf.fl_id leaf_idf)
                                       tf )
                             | Fts_and (a, b) ->
                                 let matched_a, score_a = eval a in
                                 let matched_b, score_b = eval b in
                                 ( matched_a && matched_b,
                                   if matched_a && matched_b then
                                     score_a +. score_b
                                   else 0.0 )
                             | Fts_or (a, b) ->
                                 let matched_a, score_a = eval a in
                                 let matched_b, score_b = eval b in
                                 ( matched_a || matched_b,
                                   score_a +. score_b )
                             | Fts_not (a, b) ->
                                 let matched_a, score_a = eval a in
                                 let matched_b, _ = eval b in
                                 ( matched_a && not matched_b,
                                   if matched_a && not matched_b then
                                     score_a
                                   else 0.0 )
                             | Fts_near (_, operands) ->
                                 let _, matched, tfs =
                                   List.find
                                     (fun (key, _, _) ->
                                       key = (List.hd operands).fl_id)
                                     near_results
                                 in
                                 ( matched,
                                   if not matched then 0.0
                                   else
                                     List.fold_left
                                       (fun acc (id, tf) ->
                                         if tf = 0 then acc
                                         else
                                           acc
                                           +. contribution doc len
                                                (List.assoc id leaf_idf)
                                                tf)
                                       0.0 tfs )
                           in
                           let matched, score = eval expr in
                           if matched then Some (score, doc) else None)
              in
              render_duck_results raw limit snippet_terms
                "duck-scan-degraded"

let search_sessions_duck_index duck input expr terms snippet_terms limit =
  let index = get_duck_index duck in
  if index.ix_duplicate then
    search_sessions_duck_scan duck input expr terms snippet_terms limit
  else
    let subagents =
      if input.session_id <> None then true
      else Option.value input.subagents ~default:true
    in
    let total = max 1 index.ix_live in
    let avg_len =
      max 1.0 (float_of_int index.ix_token_sum /. float_of_int total)
    in
    let idf_of_df df =
      let n = float_of_int df in
      max 1e-6 (log ((float_of_int total -. n +. 0.5) /. (n +. 0.5)))
    in
    let contribution doc idf tf =
      let tfw = doc.xd_weight *. float_of_int tf in
      let len = max 1 (Array.length doc.xd_tokens) in
      idf *. tfw *. 2.2
      /. (tfw
         +. 1.2 *. (0.25 +. 0.75 *. float_of_int len /. avg_len))
    in
    let leaves =
      match expr with
      | None ->
          List.mapi
            (fun i term ->
              {
                fl_id = i + 1;
                fl_columns = None;
                fl_anchor = false;
                fl_kind = Fts_term term;
              })
            terms
      | Some expr -> fts_leaves expr
    in
    let leaf_intervals =
      List.map
        (fun leaf -> (leaf.fl_id, idx_leaf_intervals index leaf))
        leaves
    in
    let leaf_idf =
      List.map
        (fun (id, intervals) ->
          (id, idf_of_df (Hashtbl.length intervals)))
        leaf_intervals
    in
    let positive_ids =
      match expr with
      | None -> List.map (fun leaf -> leaf.fl_id) leaves
      | Some expr -> fts_positive_leaf_ids expr
    in
    let candidates = Hashtbl.create 64 in
    List.iter
      (fun id ->
        match List.assoc_opt id leaf_intervals with
        | Some intervals ->
            Hashtbl.iter
              (fun uid _ -> Hashtbl.replace candidates uid ())
              intervals
        | None -> ())
      positive_ids;
    let tf_of id uid =
      match List.assoc_opt id leaf_intervals with
      | Some intervals ->
          Option.value
            (Option.map List.length (Hashtbl.find_opt intervals uid))
            ~default:0
      | None -> 0
    in
    (* phase 61: NEAR match and participating tf per group
       and doc, memoized by (first operand id, uid) *)
    let near_memo = Hashtbl.create 64 in
    let near_eval distance operands uid =
      let key = ((List.hd operands).fl_id, uid) in
      match Hashtbl.find_opt near_memo key with
      | Some result -> result
      | None ->
          let matched, tfs =
            fts_near_participation distance
              (List.map
                 (fun leaf ->
                   match List.assoc_opt leaf.fl_id leaf_intervals with
                   | Some intervals ->
                       Option.value (Hashtbl.find_opt intervals uid)
                         ~default:[]
                   | None -> [])
                 operands)
          in
          let result =
            ( matched,
              List.map2 (fun leaf tf -> (leaf.fl_id, tf)) operands tfs )
          in
          Hashtbl.replace near_memo key result;
          result
    in
    let raw = ref [] in
    Hashtbl.iter
      (fun uid () ->
        match Hashtbl.find_opt index.ix_docs uid with
        | None -> ()
        | Some doc -> (
            match Hashtbl.find_opt index.ix_sessions doc.xd_session_id with
            | None -> ()
            | Some session ->
                if duck_session_passes input ~subagents session then
                  let matched, score =
                    match expr with
                    | None ->
                        let score =
                          List.fold_left
                            (fun acc leaf ->
                              let tf = tf_of leaf.fl_id uid in
                              if tf = 0 then acc
                              else
                                acc
                                +. contribution doc
                                     (List.assoc leaf.fl_id leaf_idf)
                                     tf)
                            0.0 leaves
                        in
                        (score > 0.0, score)
                    | Some expr ->
                        let rec eval = function
                          | Fts_leaf leaf ->
                              let tf = tf_of leaf.fl_id uid in
                              ( tf > 0,
                                if tf = 0 then 0.0
                                else
                                  contribution doc
                                    (List.assoc leaf.fl_id leaf_idf)
                                    tf )
                          | Fts_and (a, b) ->
                              let matched_a, score_a = eval a in
                              let matched_b, score_b = eval b in
                              ( matched_a && matched_b,
                                if matched_a && matched_b then
                                  score_a +. score_b
                                else 0.0 )
                          | Fts_or (a, b) ->
                              let matched_a, score_a = eval a in
                              let matched_b, score_b = eval b in
                              (matched_a || matched_b, score_a +. score_b)
                          | Fts_not (a, b) ->
                              let matched_a, score_a = eval a in
                              let matched_b, _ = eval b in
                              ( matched_a && not matched_b,
                                if matched_a && not matched_b then
                                  score_a
                                else 0.0 )
                          | Fts_near (distance, operands) ->
                              let matched, tfs =
                                near_eval distance operands uid
                              in
                              ( matched,
                                if not matched then 0.0
                                else
                                  List.fold_left
                                    (fun acc (id, tf) ->
                                      if tf = 0 then acc
                                      else
                                        acc
                                        +. contribution doc
                                             (List.assoc id leaf_idf)
                                             tf)
                                    0.0 tfs )
                        in
                        eval expr
                  in
                  if matched then
                    raw :=
                      ( score,
                        {
                          dd_session = session;
                          dd_source = doc.xd_source;
                          dd_type = doc.xd_type;
                          dd_time = doc.xd_time;
                          dd_text = doc.xd_text;
                          dd_weight = doc.xd_weight;
                        } )
                      :: !raw))
      candidates;
    render_duck_results !raw limit snippet_terms "duck-index"

let duck_fts_forced_scan () =
  Sys.getenv_opt "OPENCODE_DUCK_FTS" = Some "scan"

let search_sessions_duck db input query =
  let parsed =
    if duck_fts_syntax query then
      match parse_fts_query query with
      | Ok expr -> Ok (Some expr)
      | Error _ as error -> error
    else Ok None
  in
  match parsed with
  | Error _ as error -> error
  | Ok expr ->
      let terms = parse_snippet_terms query in
      if expr = None && terms = [] then
        Ok
          (Json.Object
             [
               ("results", Json.Array []);
               ( "searchBackend",
                 Json.String
                   (if duck_fts_forced_scan () then
                      "duck-scan-degraded"
                    else "duck-index") );
             ])
      else
        let snippet_terms =
          match expr with
          | Some expr -> fts_positive_terms expr
          | None -> terms
        in
        let limit = clamp (Option.value input.limit ~default:5) 1 20 in
        duck_with db (fun duck ->
            if duck_fts_forced_scan () then
              search_sessions_duck_scan duck input expr terms
                snippet_terms limit
            else
              search_sessions_duck_index duck input expr terms
                snippet_terms limit)

let search_sessions db input query =
  let folded = fold_text query in
  match plain_or_query folded with
  | None -> Ok (Json.Object [ ("results", Json.Array []) ])
  | Some fallback ->
      let limit = clamp (Option.value input.limit ~default:5) 1 20 in
      let hit_limit = min 400 (max 100 (limit * 20)) in
      let filters =
        session_conditions ~prefix:"session_v2." ?session_id:input.session_id
          ?project_id:
            (if input.session_id <> None then None else input.project_id)
          ?directory:input.directory
          ~subagents:
            (if input.session_id <> None then true
             else Option.value input.subagents ~default:true)
          ()
      in
      let run_match expression =
        query_rows db
          [ "d.source_id"; "d.session_id"; "bm25(session_search, 3.0, 2.0, 1.5, 1.0)" ]
          (Printf.sprintf
             "FROM session_search JOIN session_search_document AS d ON d.id = session_search.rowid JOIN session_v2 ON session_v2.id = d.session_id WHERE session_search MATCH %s%s ORDER BY bm25(session_search, 3.0, 2.0, 1.5, 1.0) LIMIT %d"
             (text expression)
             (if filters = [] then ""
              else " AND " ^ String.concat " AND " filters)
             hit_limit)
      in
      let raw = if has_fts_syntax folded then folded else fallback in
      let hits =
        match run_match raw with
        | Ok _ as ok -> ok
        | Error _ ->
            if raw <> fallback then
              match run_match fallback with
              | Ok _ as ok -> ok
              | Error _ -> Error index_unavailable
            else Error index_unavailable
      in
      let* hits = hits in
      (* Group by session in bm25 order, at most [limit] sessions and
         [max_matches_per_session] sources each. *)
      let grouped = ref [] in
      List.iter
        (function
          | [ Some source; Some session; _ ] -> (
              match List.assoc_opt session !grouped with
              | Some sources ->
                  if
                    List.length !sources < max_matches_per_session
                    && not (List.mem source !sources)
                  then sources := !sources @ [ source ]
              | None ->
                  if List.length !grouped < limit then
                    grouped := !grouped @ [ (session, ref [ source ]) ])
          | _ -> ())
        hits;
      if !grouped = [] then Ok (Json.Object [ ("results", Json.Array []) ])
      else
        let session_ids = List.map fst !grouped in
        let in_list ids = String.concat ", " (List.map text ids) in
        let* session_rows =
          query_rows db (summary_columns "")
            (Printf.sprintf "FROM session_v2 WHERE id IN (%s)"
               (in_list session_ids))
        in
        let session_map =
          List.filter_map
            (fun row ->
              match (row, summary_of_row row) with
              | [ Some id; title; _; created; _; _ ], Some summary ->
                  Some (id, (summary, title, created))
              | _ -> None)
            session_rows
        in
        let message_ids =
          List.concat_map
            (fun (session, sources) ->
              List.filter (fun source -> source <> session) !sources)
            !grouped
        in
        let* message_rows =
          if message_ids = [] then Ok []
          else
            query_rows db
              [ "id"; "type"; "time_created"; "data" ]
              (Printf.sprintf "FROM session_message WHERE id IN (%s)"
                 (in_list message_ids))
        in
        let message_map =
          List.filter_map
            (function
              | [ Some id; Some type_; Some created; Some data ] ->
                  Some (id, (type_, created, data))
              | _ -> None)
            message_rows
        in
        let terms = parse_snippet_terms query in
        let results =
          List.filter_map
            (fun (session_id, sources) ->
              match List.assoc_opt session_id session_map with
              | None -> None
              | Some (summary, title, created) ->
                  let matches =
                    List.filter_map
                      (fun source ->
                        if source = session_id then
                          match title with
                          | Some title when title <> "" ->
                              Some
                                (Json.Object
                                   [
                                     ("type", Json.String "title");
                                     ( "time",
                                       Json.String
                                         (format_time
                                            (Option.value
                                               (Option.bind created
                                                  Int64.of_string_opt)
                                               ~default:0L)) );
                                     ( "snippet",
                                       Json.String (make_snippet title terms) );
                                   ])
                          | _ -> None
                        else
                          match List.assoc_opt source message_map with
                          | None -> None
                          | Some (type_, created, data) ->
                              let text = extract_indexed_text type_ data in
                              if text = "" then None
                              else
                                Some
                                  (Json.Object
                                     [
                                       ("messageID", Json.String source);
                                       ("type", Json.String type_);
                                       ( "time",
                                         Json.String
                                           (format_time
                                              (Option.value
                                                 (Int64.of_string_opt created)
                                                 ~default:0L)) );
                                       ( "snippet",
                                         Json.String (make_snippet text terms)
                                       );
                                     ]))
                      !sources
                  in
                  if matches = [] then None
                  else
                    match summary with
                    | Json.Object fields ->
                        Some
                          (Json.Object
                             (fields @ [ ("matches", Json.Array matches) ]))
                    | other -> Some other)
            !grouped
        in
        Ok (Json.Object [ ("results", Json.Array results) ])

(* SessionSearch.search: empty query lists sessions, otherwise FTS. *)
let search db input =
  match input.query with
  | None ->
      if Duck_backend.enabled () then list_sessions_duck db input
      else list_sessions db input
  | Some query ->
      let query = trim_query query in
      if query = "" then
        if Duck_backend.enabled () then list_sessions_duck db input
        else list_sessions db input
      else if Duck_backend.enabled () then
        search_sessions_duck db input query
      else search_sessions db input query

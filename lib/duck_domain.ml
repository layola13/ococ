(* Duck_domain: the ococ domain semantics that used to
   live inside Duck_db (machine / account_state /
   permission, session_message / session_v2 / project /
   workspace / instruction / job / account / event /
   session_asset, artifact / automation / blob family,
   codemode_repl, session_part, credential / env_secret,
   and the fk_* parent checks).  Phase 223 memory: the
   standalone duck daemon serves generic row ops, kv,
   event_sequence and FTS only, so these roughly 5.5k
   lines of embedded-only semantics moved verbatim to
   their own module and no longer link into the duck
   binary (frame descriptors are counted per linked
   module, and the descriptor hash table halves below
   16384).  Semantics are unchanged: the code is the
   same text, [open Duck_db] gives it the core entries
   (the phase-84 lock is recursive, so calling the
   wrapped core entries from inside a domain entry
   point is the same critical section), and each domain
   entry point keeps its phase-84 with_db_lock wrapper
   at the end of this file.  kv, event_sequence, the
   p15_* generic put helpers and table_columns /
   table_names / import_rows stay in Duck_db because
   the daemon and the qualified row ops call them. *)

open Duck_db

(* ---- machine / account_state semantics (phase 4) ----

   Shapes mirror sqlite_store schema: machine(id text PK, key text
   NULL until joined, time_created integer); account_state(id
   integer PK, active_account_id text, active_org_id text) as a
   singleton row id=1.  The account_state FK to account(id) ON
   DELETE SET NULL is enforced at the raw row layer since
   phase 24 (see [fk_registry]). *)


let machine_init db =
  match create_table db machine_table machine_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db machine_table <> None -> Ok ()
  | Error _ as e -> e

(* INSERT ... ON CONFLICT(id) DO NOTHING *)
let machine_insert_ignore_classified db ~now_ms id =
  match check_cells_classified [ Text id ] with
  | Error _ as e -> e
  | Ok () -> (
      match select_all_classified db machine_table with
      | Error _ as e -> e
      | Ok rows ->
          if
            List.exists
              (function Text k :: _ -> k = id | _ -> false)
              rows
          then Ok ()
          else
            insert_classified db machine_table
              [ Text id; Null; Int now_ms ])

let machine_insert_ignore db ~now_ms id =
  Result.map_error classified_error_to_string
    (machine_insert_ignore_classified db ~now_ms id)

(* UPDATE machine SET key = ? WHERE id = ? (no row: no-op, as SQL) *)
let machine_set_key_classified db id key =
  match check_cells_classified [ Text id; Text key ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db machine_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ machine_table))
      | Some t ->
          map_rows_journal_classified db t
            (function
              | [ Text k; _; created ] when k = id ->
                  [ Text k; Text key; created ]
              | row -> row)
          |> Result.map (fun () -> ()))

let machine_set_key db id key =
  Result.map_error classified_error_to_string
    (machine_set_key_classified db id key)

let machine_delete_classified db id =
  delete_where_classified db machine_table (function
    | Text k :: _ -> k = id | _ -> false)

let machine_delete db id =
  Result.map_error classified_error_to_string
    (machine_delete_classified db id)

(* (id, key option) rows in insertion order *)
let machine_all_classified db =
  Result.map
    (fun rows ->
      List.filter_map
        (function
          | [ Text id; Null; _ ] -> Some (id, None)
          | [ Text id; Text key; _ ] -> Some (id, Some key)
          | _ -> None)
        rows)
    (select_all_classified db machine_table)

let machine_all db =
  match machine_all_classified db with
  | Ok rows -> rows
  | Error _ -> []



let account_state_init db =
  match create_table db account_state_table account_state_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db account_state_table <> None -> Ok ()
  | Error _ as e -> e

let account_state_get_classified db =
  Result.map
    (fun rows ->
      List.find_map
        (function
          | [ Int 1L; account; org ] ->
              let text = function Text s -> Some s | _ -> None in
              Some (text account, text org)
          | _ -> None)
        rows)
    (select_all_classified db account_state_table)

let account_state_get db =
  match account_state_get_classified db with
  | Ok v -> v
  | Error _ -> None

let account_state_set_classified db account org =
  let cell = function Some s -> Text s | None -> Null in
  match check_cells_classified [ cell account; cell org ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db account_state_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ account_state_table))
      | Some t -> (
          (* phase 293: this direct materialize was the
             last domain entry without the phase-287
             identical-rename rebind offer (probe-pinned
             replaced-under-us on first touch after an
             identical rename); lazy-cold only, like the
             phase-290 entries *)
          maybe_rebind_for_table db t;
          match materialize_classified t with
          | Error _ as e -> e
          | Ok () ->
          let row = [ Int 1L; cell account; cell org ] in
          if
            List.exists
              (function Int 1L :: _ -> true | _ -> false)
              t.rows
          then begin
            map_rows_journal_classified db t
              (function Int 1L :: _ -> row | r -> r)
            |> Result.map (fun () -> ())
          end
          else insert_classified db account_state_table row))

let account_state_set db account org =
  Result.map_error classified_error_to_string
    (account_state_set_classified db account org)

let account_state_clear_classified db =
  delete_where_classified db account_state_table (fun _ -> true)

let account_state_clear db =
  Result.map_error classified_error_to_string
    (account_state_clear_classified db)

(* FK ON DELETE SET NULL compensation (phase 20): deleting the
   active account nulls account_state.active_account_id (the
   org selection stays, as in sqlite).  True when changed. *)
let account_state_clear_active db account_id =
  match account_state_get db with
  | Some (Some active, org) when active = account_id ->
      Result.map (fun () -> true) (account_state_set db None org)
  | _ -> Ok false

(* Phase 95: the plain form above reads a corrupt /
   missing / unreadable account_state table as "not the
   active account" ([Ok false], indistinguishable from a
   genuine mismatch); the classified twin refuses on the
   classified read and writes nothing. *)
let account_state_clear_active_classified db account_id =
  match account_state_get_classified db with
  | Error _ as e -> e
  | Ok (Some (Some active, org)) when active = account_id ->
      Result.map (fun () -> true)
        (account_state_set_classified db None org)
  | Ok _ -> Ok false

(* ---- permission / event_sequence semantics (phase 5) ----

   permission(id PK, project_id, action, resource, time_created,
   time_updated); FK to project ON DELETE CASCADE enforced at
   the raw row layer since phase 24.
   event_sequence(aggregate_id PK, seq, owner_id): seq -1 is the
   claimed-but-no-event sentinel (latest_seq reports None);
   owner claim/append are single read-modify-writes meant to run
   under Duck_backend's advisory lock, so owner atomicity is not
   degraded versus the sqlite upsert. *)



let permission_init db =
  match create_table db permission_table permission_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db permission_table <> None -> Ok ()
  | Error _ as e -> e

type permission_row = {
  p_id : string;
  p_project_id : string;
  p_action : string;
  p_resource : string;
  p_created : int64;
  p_updated : int64;
}

(* Phase 91: classified twins for the session-content /
   permission / event-sequence domain getters, same pattern
   as phase 88-90: kind at the raise site, historical forms
   swallow exactly as before, missing rows stay [Ok None] /
   [Ok []].  A corrupt session_part table no longer reads as
   an empty message body, a corrupt session_asset as no
   attachments, a corrupt permission table as no granted
   permissions, a corrupt event_sequence as seq reset to
   -1/0 (duplicate seqs on append). *)
let permission_list_classified db project_id =
  let parse rows =
    rows
    |> List.filter_map (function
         | [ Text id; Text project; Text action; Text resource;
             Int created; Int updated ]
           when project = project_id ->
             Some
               { p_id = id; p_project_id = project; p_action = action;
                 p_resource = resource; p_created = created;
                 p_updated = updated }
         | _ -> None)
    |> List.stable_sort (fun a b -> Int64.compare a.p_created b.p_created)
  in
  match
    keyed_rows_classified_opt db permission_table "project_id"
      (Text project_id)
  with
  | Some result -> Result.map parse result
  | None ->
      Result.map parse (select_all_classified db permission_table)

let permission_list db project_id =
  match permission_list_classified db project_id with
  | Ok rows -> rows
  | Error _ -> []

(* Phase 101: classified twins for the permission /
   event_sequence writes (the write side of the phase-91
   getter group).  Seven plain writes answer corrupt / io /
   no-table refusals as indistinguishable bare strings;
   event_sequence_release goes further and swallows the
   read failure into [Ok false] -- a corrupt segment, a
   missing table and a deleted base all read as "not our
   claim", so a caller cannot tell a released claim from an
   unreadable one.  claim/append/upsert probe through the
   swallowing getter too, and are only stopped from
   resetting seq / stealing the claim by [event_sequence_put]
   materializing the table first, again as a bare string
   (append's foreign-owner refusal is the same shape).
   The twins probe through the classified getter and refuse
   on a failed read, writing nothing; kind at the raise
   site, historical message verbatim.  Plain forms keep
   their exact historical behaviour, swallowing included;
   the non-swallowing ones become the twins' string
   wrappers. *)

(* INSERT OR IGNORE: existing id is a no-op *)
let permission_insert_ignore_classified db row =
  match
    check_cells_classified
      [ Text row.p_id; Text row.p_project_id; Text row.p_action;
        Text row.p_resource ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match select_all_classified db permission_table with
      | Error _ as e -> e
      | Ok rows ->
          if List.exists (function Text k :: _ -> k = row.p_id | _ -> false) rows
          then Ok ()
          else
            insert_classified db permission_table
              [ Text row.p_id; Text row.p_project_id; Text row.p_action;
                Text row.p_resource; Int row.p_created; Int row.p_updated ])

let permission_insert_ignore db row =
  Result.map_error classified_error_to_string
    (permission_insert_ignore_classified db row)

let permission_update_classified db ~id ~action ~resource ~now_ms =
  match check_cells_classified [ Text action; Text resource ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db permission_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ permission_table))
      | Some t ->
          map_rows_journal_classified db t
            (function
              | [ Text k; project; _; _; created; _ ] when k = id ->
                  [ Text k; project; Text action; Text resource; created;
                    Int now_ms ]
              | row -> row)
          |> Result.map (fun () -> ()))

let permission_update db ~id ~action ~resource ~now_ms =
  Result.map_error classified_error_to_string
    (permission_update_classified db ~id ~action ~resource ~now_ms)

let permission_delete_classified db id =
  delete_where_classified db permission_table (function
    | Text k :: _ -> k = id | _ -> false)

let permission_delete db id =
  Result.map_error classified_error_to_string
    (permission_delete_classified db id)


(* ---- session_message semantics (phase 6) ----

   Shape mirrors sqlite_store schema: session_message(id PK,
   session_id, type, seq, time_created, time_updated, data).
   The FK to session_v2(id) ON DELETE CASCADE is enforced at
   the raw row layer since phase 24: deleting a session row
   cascades its messages (orphans remain possible only via
   FK-suspended import of pre-enforcement data).  Unique (session_id, seq) and
   id uniqueness are enforced.  [data] is the message JSON
   envelope: since phase 17 assistant parts split into
   session_part rows exactly like sqlite (envelope keeps
   content: []); pre-phase-17 duck rows carry parts inline in
   [data] with no part rows, and decode merges part rows
   ahead of any inline content so both shapes read back. *)



let session_message_init db =
  match create_table db session_message_table session_message_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db session_message_table <> None -> Ok ()
  | Error _ as e -> e

(* Phase 88: core domain getters classified
   (session_message / session_v2 / project / account /
   control_account).  The historical forms swallow every
   failure as missing/empty/false, so a corrupt or
   unreadable table answers exactly like no data; the
   classified twins surface the kind (corrupt/io/other,
   incl. no such table) and the historical forms keep
   swallowing exactly as before.  Missing rows stay
   [Ok None] / [Ok []] / [Ok false]. *)
let session_message_all_classified db =
  Result.map
    (List.filter_map session_message_row_of_cells)
    (select_all_classified db session_message_table)

let session_message_all db =
  match session_message_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let session_message_index db =
  match db.sm_index with
  | Some index -> index
  | None ->
      let by_id = Hashtbl.create 1024 in
      let max_seq = Hashtbl.create 64 in
      List.iter
        (fun r ->
          Hashtbl.replace by_id r.sm_id (session_message_cells r);
          let cur =
            Option.value (Hashtbl.find_opt max_seq r.sm_session_id)
              ~default:(-1)
          in
          if r.sm_seq > cur then
            Hashtbl.replace max_seq r.sm_session_id r.sm_seq)
        (session_message_all db);
      let index = (by_id, max_seq) in
      db.sm_index <- Some index;
      index

let session_message_index_add db row =
  match db.sm_index with
  | None -> ()
  | Some (by_id, max_seq) ->
      Hashtbl.replace by_id row.sm_id (session_message_cells row);
      let cur =
        Option.value (Hashtbl.find_opt max_seq row.sm_session_id)
          ~default:(-1)
      in
      if row.sm_seq > cur then
        Hashtbl.replace max_seq row.sm_session_id row.sm_seq

let session_message_get_gen db id ~cache_empty_on_error =
  match db.sm_index with
  | Some (by_id, _) ->
      Ok
        (match Hashtbl.find_opt by_id id with
         | Some cells -> session_message_row_of_cells cells
         | None -> None)
  | None -> (
      (* phase 42: probe by id instead of building the
         full-table index; last parseable row wins, as the
         index's [Hashtbl.replace] build defined *)
      match
        keyed_rows_classified_opt db session_message_table "id"
          (Text id)
      with
      | Some result ->
          Result.map
            (List.fold_left
               (fun acc cells ->
                 match session_message_row_of_cells cells with
                 | Some _ as r -> r
                 | None -> acc)
               None)
            result
      | None -> (
          (* build the index from the classified scan; on
             error nothing is cached, so a later retry can
             still see the table (the historical scan
             cached the empty index) *)
          match session_message_all_classified db with
          | Error _ as e ->
              if cache_empty_on_error then
                db.sm_index <-
                  Some (Hashtbl.create 1024, Hashtbl.create 64);
              e
          | Ok rows ->
              let by_id = Hashtbl.create 1024 in
              let max_seq = Hashtbl.create 64 in
              List.iter
                (fun r ->
                  Hashtbl.replace by_id r.sm_id
                    (session_message_cells r);
                  let cur =
                    Option.value
                      (Hashtbl.find_opt max_seq r.sm_session_id)
                      ~default:(-1)
                  in
                  if r.sm_seq > cur then
                    Hashtbl.replace max_seq r.sm_session_id r.sm_seq)
                rows;
              db.sm_index <- Some (by_id, max_seq);
              Ok
                (match Hashtbl.find_opt by_id id with
                 | Some cells -> session_message_row_of_cells cells
                 | None -> None)))

let session_message_get_classified db id =
  session_message_get_gen db id ~cache_empty_on_error:false

let session_message_get db id =
  match
    session_message_get_gen db id ~cache_empty_on_error:true
  with
  | Ok v -> v
  | Error _ -> None

let session_message_seq_of db session_id id =
  match session_message_get db id with
  | Some r when r.sm_session_id = session_id -> Some r.sm_seq
  | _ -> None

(* Rows of one session in seq order; [desc] reverses, [type_]
   filters, [limit] truncates after ordering (sqlite semantics). *)
let session_message_list_classified db session_id ?(desc = false)
    ?limit ?type_ () =
  Result.map
    (fun rows ->
      let rows =
        rows
        |> List.filter (fun r ->
               r.sm_session_id = session_id
               && (match type_ with
                   | None -> true
                   | Some t -> r.sm_type = t))
        |> List.stable_sort (fun a b -> compare a.sm_seq b.sm_seq)
      in
      let rows = if desc then List.rev rows else rows in
      match limit with
      | None -> rows
      | Some n ->
          let rec take n = function
            | [] -> []
            | _ :: _ when n <= 0 -> []
            | x :: rest -> x :: take (n - 1) rest
          in
          take n rows)
    (keyed_list_classified db session_message_table "session_id"
       (Text session_id) session_message_row_of_cells (fun () ->
         scan_list_by_classified db session_message_table
           "session_id" session_id session_message_row_of_cells))

let session_message_list db session_id ?desc ?limit ?type_ () =
  match
    session_message_list_classified db session_id ?desc ?limit
      ?type_ ()
  with
  | Ok rows -> rows
  | Error _ -> []

(* Append with seq = max(seq)+1 for the session (first is 0),
   mirroring append_message.  Duplicate id is an honest error. *)
let session_message_append db ~id ~session_id ~type_ ~created ~data =
  match check_cells [ Text id; Text session_id; Text type_; Text data ] with
  | Error _ as e -> e
  | Ok () -> (
      (* phase 42: when the covering segments are there and
         the full-table index is not built, answer the
         duplicate-id and max-seq questions from metadata
         (shape-checked, so malformed rows count exactly as
         the index build counted them: not at all) instead
         of materializing every message on a cold append *)
      let meta_shape = function
        | [ Meta_text_len _; Meta_text_len _; Meta_text_len _;
            Meta_int seq; Meta_int _; Meta_int _; Meta_text_len _ ] ->
            Some seq
        | _ -> None
      in
      let via_meta =
        if db.sm_index <> None then None
        else
          match
            ( keyed_meta_opt db session_message_table "id" (Text id),
              keyed_meta_opt db session_message_table "session_id"
                (Text session_id) )
          with
          | Some (Ok dup), Some (Ok mine) ->
              let exists =
                List.exists
                  (fun m -> meta_shape m.meta_cells <> None)
                  dup
              in
              let max_seq =
                List.fold_left
                  (fun acc m ->
                    match meta_shape m.meta_cells with
                    | Some seq -> max acc (Int64.to_int seq)
                    | None -> acc)
                  (-1) mine
              in
              Some (exists, max_seq)
          | _ -> None
      in
      let exists, max_seq =
        match via_meta with
        | Some pair -> pair
        | None ->
            let by_id, max_seq = session_message_index db in
            ( Hashtbl.mem by_id id,
              Option.value (Hashtbl.find_opt max_seq session_id)
                ~default:(-1) )
      in
      if exists then Error ("session_message id exists: " ^ id)
      else
        let seq = max_seq + 1 in
        let row =
          { sm_id = id; sm_session_id = session_id; sm_type = type_;
            sm_seq = seq; sm_created = created; sm_updated = created;
            sm_data = data }
        in
        match insert db session_message_table (session_message_cells row) with
        | Ok () ->
            session_message_index_add db row;
            Ok seq
        | Error _ as e -> e)

(* Insert at an explicit seq (save_session rewrite); duplicate
   id or (session_id, seq) is an honest error. *)
let session_message_insert db row =
  match
    check_cells
      [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
        Text row.sm_data ]
  with
  | Error _ as e -> e
  | Ok () ->
      let by_id, _ = session_message_index db in
      if Hashtbl.mem by_id row.sm_id then
        Error ("session_message id exists: " ^ row.sm_id)
      else if
        List.exists
          (fun r ->
            r.sm_session_id = row.sm_session_id && r.sm_seq = row.sm_seq)
          (session_message_all db)
      then Error "session_message (session_id, seq) exists"
      else
        match insert db session_message_table (session_message_cells row) with
        | Ok () ->
            session_message_index_add db row;
            Ok ()
        | Error _ as e -> e

(* Phase 98: classified twins for the session_message
   domain writes.  Two plain writes swallow their internal
   reads and act on the empty answer: [session_message_insert]
   builds its duplicate checks on the swallowing index/scan,
   so on a corrupt message segment it blind-inserts a
   duplicate id and a duplicate (session_id, seq) row
   (200 -> 202 in the phase-98 fixture);
   [session_message_append] is defended by the covering-meta
   path when both index segments are persisted, but with no
   meta path (no declared/persisted index) its fallback index
   build swallows the same corruption and appends a duplicate
   id at seq 0 -- a seq reset.  The twins refuse on the
   classified internal reads (kind at the raise site,
   historical message verbatim) and write nothing; the plain
   append/insert keep their exact historical behaviour,
   swallowing included -- the twins are the safe shape.  The
   remaining four writes did not swallow; their plain forms
   become string wrappers over the twins below.  Note the
   append twin keeps the meta path's phase-29 visibility:
   covering metadata does not read row bytes, so row
   corruption under a persisted index segment stays invisible
   to append (exactly as plain), while insert's scan refuses
   it. *)

(* Classified index build: like [session_message_index] but a
   failed scan refuses and caches nothing, so a later retry
   can still see the table. *)
let session_message_index_classified db =
  match db.sm_index with
  | Some index -> Ok index
  | None -> (
      match session_message_all_classified db with
      | Error _ as e -> e
      | Ok rows ->
          let by_id = Hashtbl.create 1024 in
          let max_seq = Hashtbl.create 64 in
          List.iter
            (fun r ->
              Hashtbl.replace by_id r.sm_id
                (session_message_cells r);
              let cur =
                Option.value
                  (Hashtbl.find_opt max_seq r.sm_session_id)
                  ~default:(-1)
              in
              if r.sm_seq > cur then
                Hashtbl.replace max_seq r.sm_session_id r.sm_seq)
            rows;
          let index = (by_id, max_seq) in
          db.sm_index <- Some index;
          Ok index)

let session_message_append_classified db ~id ~session_id ~type_
    ~created ~data =
  match
    check_cells_classified
      [ Text id; Text session_id; Text type_; Text data ]
  with
  | Error _ as e -> e
  | Ok () -> (
      let meta_shape = function
        | [ Meta_text_len _; Meta_text_len _; Meta_text_len _;
            Meta_int seq; Meta_int _; Meta_int _; Meta_text_len _ ]
          ->
            Some seq
        | _ -> None
      in
      (* Same probe order as plain append, but a meta error
         refuses instead of falling through to the swallowing
         index build, and the scan fallback is the classified
         index build. *)
      let probe =
        if db.sm_index <> None then
          match session_message_index_classified db with
          | Error _ as e -> e
          | Ok (by_id, max_seq) ->
              Ok
                ( Hashtbl.mem by_id id,
                  Option.value
                    (Hashtbl.find_opt max_seq session_id)
                    ~default:(-1) )
        else
          match
            ( keyed_meta_classified_opt db session_message_table
                "id" (Text id),
              keyed_meta_classified_opt db session_message_table
                "session_id" (Text session_id) )
          with
          | Some (Error _ as e), _ -> e
          | _, Some (Error _ as e) -> e
          | Some (Ok dup), Some (Ok mine) ->
              let exists =
                List.exists
                  (fun m -> meta_shape m.meta_cells <> None)
                  dup
              in
              let max_seq =
                List.fold_left
                  (fun acc m ->
                    match meta_shape m.meta_cells with
                    | Some seq -> max acc (Int64.to_int seq)
                    | None -> acc)
                  (-1) mine
              in
              Ok (exists, max_seq)
          | _ -> (
              match session_message_index_classified db with
              | Error _ as e -> e
              | Ok (by_id, max_seq) ->
                  Ok
                    ( Hashtbl.mem by_id id,
                      Option.value
                        (Hashtbl.find_opt max_seq session_id)
                        ~default:(-1) ))
      in
      match probe with
      | Error _ as e -> e
      | Ok (true, _) ->
          Error
            (classified Other_error
               ("session_message id exists: " ^ id))
      | Ok (false, max_seq) ->
          let seq = max_seq + 1 in
          let row =
            { sm_id = id; sm_session_id = session_id;
              sm_type = type_; sm_seq = seq; sm_created = created;
              sm_updated = created; sm_data = data }
          in
          match
            insert_classified db session_message_table
              (session_message_cells row)
          with
          | Ok () ->
              session_message_index_add db row;
              Ok seq
          | Error _ as e -> e)

let session_message_insert_classified db row =
  match
    check_cells_classified
      [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
        Text row.sm_data ]
  with
  | Error _ as e -> e
  | Ok () -> (
      (* One classified scan answers both duplicate checks;
         plain insert split them across the swallowing index
         and the swallowing scan. *)
      match session_message_all_classified db with
      | Error _ as e -> e
      | Ok rows ->
          if List.exists (fun r -> r.sm_id = row.sm_id) rows then
            Error
              (classified Other_error
                 ("session_message id exists: " ^ row.sm_id))
          else if
            List.exists
              (fun r ->
                r.sm_session_id = row.sm_session_id
                && r.sm_seq = row.sm_seq)
              rows
          then
            Error
              (classified Other_error
                 "session_message (session_id, seq) exists")
          else
            match
              insert_classified db session_message_table
                (session_message_cells row)
            with
            | Ok () ->
                session_message_index_add db row;
                Ok ()
            | Error _ as e -> e)

(* Insert without duplicate scans; caller has pre-validated id
   and (session_id, seq) uniqueness (save_session rewrite). *)
let session_message_insert_unchecked_classified db row =
  match
    check_cells_classified
      [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
        Text row.sm_data ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match
        insert_classified db session_message_table
          (session_message_cells row)
      with
      | Ok () ->
          session_message_index_add db row;
          Ok ()
      | Error _ as e -> e)

let session_message_insert_unchecked db row =
  Result.map_error classified_error_to_string
    (session_message_insert_unchecked_classified db row)

(* UPDATE type/time_updated/data WHERE id AND session_id;
   false when no such row (sqlite update_message semantics). *)
let session_message_update_classified db ~session_id ~id ~type_
    ~updated ~data =
  match check_cells_classified [ Text type_; Text data ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_message_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ session_message_table))
      | Some t ->
          let found = ref false in
          match
            map_rows_journal_classified db t
              (fun cells ->
                match session_message_row_of_cells cells with
                | Some r
                  when r.sm_id = id && r.sm_session_id = session_id ->
                    found := true;
                    session_message_cells
                      { r with sm_type = type_; sm_updated = updated;
                               sm_data = data }
                | _ -> cells)
          with
          | Error _ as e -> e
          | Ok () ->
              if !found then db.sm_index <- None;
              Ok !found)

let session_message_update db ~session_id ~id ~type_ ~updated ~data =
  Result.map_error classified_error_to_string
    (session_message_update_classified db ~session_id ~id ~type_
       ~updated ~data)

let session_message_delete_classified db id =
  db.sm_index <- None;
  Result.map (fun n -> n > 0)
    (delete_where_classified db session_message_table (function
      | Text k :: _ -> k = id | _ -> false))

let session_message_delete db id =
  Result.map_error classified_error_to_string
    (session_message_delete_classified db id)

let session_message_delete_session_classified db session_id =
  db.sm_index <- None;
  delete_where_classified db session_message_table (function
    | _ :: Text s :: _ -> s = session_id | _ -> false)

let session_message_delete_session db session_id =
  Result.map_error classified_error_to_string
    (session_message_delete_session_classified db session_id)

(* ---- session_v2 semantics (phase 8) ----

   Full 37-column row as cells, column order = sqlite_store
   [session_columns].  cost (real) is stored as Text "%g", the
   same rendering the sqlite path writes; readers parse it back.
   FK to project is enforced at the raw row layer since
   phase 24; the session_search FTS triggers are not seen on
   the duck side (the duck search index reads rows directly). *)



let session_v2_init db =
  match create_table db session_v2_table session_v2_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db session_v2_table <> None -> Ok ()
  | Error _ as e -> e

let session_v2_id_of = function Text id :: _ -> Some id | _ -> None

let session_v2_all_classified db =
  Result.map
    (List.filter (fun r -> List.length r = 37))
    (select_all_classified db session_v2_table)

let session_v2_all db =
  match session_v2_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let session_v2_get_classified db id =
  keyed_first_classified db session_v2_table "id" (Text id)
    (fun r ->
      if List.length r = 37 && session_v2_id_of r = Some id then Some r
      else None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> session_v2_id_of r = Some id))
        (session_v2_all_classified db))

let session_v2_get db id =
  match session_v2_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* phase 42: existence from covering metadata when the
   segment is there (37-cell shape, as [session_v2_all]
   defines it), without fetching the 37-column row.
   Phase 88: the classified twin keeps the meta path's
   kind; note the covering meta path does not read row
   bytes, so row corruption stays invisible there
   (phase-29 visibility, unchanged). *)
let session_v2_exists_classified db id =
  match
    keyed_meta_classified_opt db session_v2_table "id" (Text id)
  with
  | Some result ->
      Result.map
        (List.exists (fun m -> List.length m.meta_cells = 37))
        result
  | None ->
      Result.map (fun v -> v <> None)
        (session_v2_get_classified db id)

let session_v2_exists db id =
  match session_v2_exists_classified db id with
  | Ok v -> v
  | Error _ -> false

(* Insert or replace by id, preserving row position on replace. *)
let session_v2_upsert db cells =
  if List.length cells <> 37 then Error "session_v2 column count mismatch"
  else
    match session_v2_id_of cells with
    | None -> Error "session_v2 id must be text"
    | Some id -> (
        match check_cells cells with
        | Error _ as e -> e
        | Ok () -> (
            match find_table db session_v2_table with
            | None -> Error ("no such table: " ^ session_v2_table)
            | Some t ->
                if session_v2_exists db id then begin
                  map_rows_journal db t
                    (fun row ->
                      if session_v2_id_of row = Some id then cells else row)
                  |> Result.map (fun () -> ())
                end
                else insert db session_v2_table cells))

(* Phase 99: classified twins for the session_v2 writes.
   The plain upsert probes existence through the swallowing
   [session_v2_exists]: with no persisted index segment a
   corrupt session segment reads as "no such id" and the
   upsert blind-inserts a duplicate id row; the plain touch
   reads through the swallowing getter and answers [Ok false]
   for a row that exists (also on a missing table / deleted
   base).  The twins probe through the classified
   exists/getter and refuse on a failed read, writing
   nothing; kind at the raise site, historical message
   verbatim.  The plain upsert/touch keep their exact
   historical behaviour, swallowing included; delete (no
   swallow) becomes the twin's string wrapper.  Note the
   upsert twin keeps the meta path's phase-29 visibility:
   covering metadata answers existence without reading row
   bytes, so on a corrupt segment with a persisted index the
   refusal surfaces from the map-rows materialize instead. *)
let session_v2_upsert_classified db cells =
  if List.length cells <> 37 then
    Error (classified Other_error "session_v2 column count mismatch")
  else
    match session_v2_id_of cells with
    | None -> Error (classified Other_error "session_v2 id must be text")
    | Some id -> (
        match check_cells_classified cells with
        | Error _ as e -> e
        | Ok () -> (
            match find_table db session_v2_table with
            | None ->
                Error
                  (classified Other_error
                     ("no such table: " ^ session_v2_table))
            | Some t -> (
                match session_v2_exists_classified db id with
                | Error _ as e -> e
                | Ok true ->
                    map_rows_journal_classified db t
                      (fun row ->
                        if session_v2_id_of row = Some id then cells
                        else row)
                    |> Result.map (fun () -> ())
                | Ok false -> insert_classified db session_v2_table cells)))

let session_v2_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db session_v2_table (fun row ->
         session_v2_id_of row = Some id))

let session_v2_delete db id =
  Result.map_error classified_error_to_string
    (session_v2_delete_classified db id)

(* UPDATE time_updated WHERE id; false when no such row. *)
let session_v2_touch db id now_ms =
  match session_v2_get db id with
  | None -> Ok false
  | Some row ->
      let cells =
        List.mapi (fun i c -> if i = 28 then Int now_ms else c) row
      in
      Result.map (fun () -> true) (session_v2_upsert db cells)

let session_v2_touch_classified db id now_ms =
  match session_v2_get_classified db id with
  | Error _ as e -> e
  | Ok None -> Ok false
  | Ok (Some row) ->
      let cells =
        List.mapi (fun i c -> if i = 28 then Int now_ms else c) row
      in
      Result.map (fun () -> true) (session_v2_upsert_classified db cells)

(* ---- project / workspace semantics (phase 10) ----

   project: 14 columns, column order = sqlite_store schema.
   FK referrers (permission/project_directory/session_v2/
   worktree/env_secret ON DELETE CASCADE) are enforced at the
   raw row layer since phase 24: deleting a project row here
   cascades them (recursively through session_v2).  workspace: 5 columns, no FK in the
   current schema; no OCaml caller reads or writes it yet (only
   schema/migrations), so lib/workspace_store.ml is the wiring
   point, like account_state in phase 4. *)



let project_init db =
  match create_table db project_table project_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db project_table <> None -> Ok ()
  | Error _ as e -> e

type project_row = {
  pr_id : string;
  pr_worktree : string;
  pr_vcs : string option;
  pr_name : string option;
  pr_icon_url : string option;
  pr_icon_url_override : string option;
  pr_icon_color : string option;
  pr_created : int64;
  pr_updated : int64;
  pr_initialized : int64 option;
  pr_active : int64;
  pr_archived : int64 option;
  pr_sandboxes : string;
  pr_commands : string option;
}

let project_cells r =
  let text = function Some s -> Text s | None -> Null in
  let int = function Some n -> Int n | None -> Null in
  [ Text r.pr_id; Text r.pr_worktree; text r.pr_vcs; text r.pr_name;
    text r.pr_icon_url; text r.pr_icon_url_override;
    text r.pr_icon_color; Int r.pr_created; Int r.pr_updated;
    int r.pr_initialized; Int r.pr_active; int r.pr_archived;
    Text r.pr_sandboxes; text r.pr_commands ]

let project_row_of_cells = function
  | [ Text id; Text worktree; vcs; name; icon_url; icon_override;
      icon_color; Int created; Int updated; initialized; Int active;
      archived; Text sandboxes; commands ] ->
      let text = function Text s -> Some s | _ -> None in
      let int = function Int n -> Some n | _ -> None in
      Some
        { pr_id = id; pr_worktree = worktree; pr_vcs = text vcs;
          pr_name = text name; pr_icon_url = text icon_url;
          pr_icon_url_override = text icon_override;
          pr_icon_color = text icon_color; pr_created = created;
          pr_updated = updated; pr_initialized = int initialized;
          pr_active = active; pr_archived = int archived;
          pr_sandboxes = sandboxes; pr_commands = text commands }
  | _ -> None

let project_all_classified db =
  Result.map
    (List.filter_map project_row_of_cells)
    (select_all_classified db project_table)

let project_all db =
  match project_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let project_get_classified db id =
  keyed_first_classified db project_table "id" (Text id)
    (fun cells ->
      match project_row_of_cells cells with
      | Some r when r.pr_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.pr_id = id))
        (project_all_classified db))

let project_get db id =
  match project_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* INSERT OR IGNORE by id: existing row is a no-op. *)
let project_insert_ignore db row =
  match check_cells (project_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if project_get db row.pr_id <> None then Ok ()
      else insert db project_table (project_cells row)

(* sqlite_store upsert_project: insert with sandboxes "[]",
   time_active = now; on conflict update vcs and time_updated
   only (worktree/name keep the first write). *)
let project_upsert db ~id ~worktree ~vcs ~name ~now_ms =
  match
    check_cells
      [ Text id; Text worktree;
        (match vcs with Some s -> Text s | None -> Null);
        (match name with Some s -> Text s | None -> Null) ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db project_table with
      | None -> Error ("no such table: " ^ project_table)
      | Some t ->
          if project_get db id <> None then begin
            map_rows_journal db t (fun row ->
                match project_row_of_cells row with
                | Some r when r.pr_id = id ->
                    project_cells
                      { r with pr_vcs = vcs; pr_updated = now_ms }
                | _ -> row)
            |> Result.map (fun () -> ())
          end
          else
            insert db project_table
              (project_cells
                 { pr_id = id; pr_worktree = worktree; pr_vcs = vcs;
                   pr_name = name; pr_icon_url = None;
                   pr_icon_url_override = None; pr_icon_color = None;
                   pr_created = now_ms; pr_updated = now_ms;
                   pr_initialized = None; pr_active = now_ms;
                   pr_archived = None; pr_sandboxes = "[]";
                   pr_commands = None }))

(* INSERT OR IGNORE (id, worktree, sandboxes, time_created,
   time_updated) parent-row ensure used before FK writes;
   time_active takes the schema DEFAULT 0. *)
let project_ensure db ~id ~worktree ~now_ms =
  project_insert_ignore db
    { pr_id = id; pr_worktree = worktree; pr_vcs = None;
      pr_name = None; pr_icon_url = None; pr_icon_url_override = None;
      pr_icon_color = None; pr_created = now_ms; pr_updated = now_ms;
      pr_initialized = None; pr_active = 0L; pr_archived = None;
      pr_sandboxes = "[]"; pr_commands = None }

(* Phase 99: classified twins for the project writes.  The
   plain insert_ignore/upsert/ensure probe through the
   swallowing [project_get]: on a corrupt project segment (or
   a deleted base file) an existing id reads as absent and
   each blind-inserts a duplicate id row, resetting
   time_created/time_active.  The twins probe through
   [project_get_classified] and refuse on a failed read,
   writing nothing; kind at the raise site, historical
   message verbatim.  The plain forms keep their exact
   historical behaviour, swallowing included; delete (no
   swallow) becomes the twin's string wrapper. *)
let project_insert_ignore_classified db row =
  match check_cells_classified (project_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match project_get_classified db row.pr_id with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None -> insert_classified db project_table (project_cells row))

let project_upsert_classified db ~id ~worktree ~vcs ~name ~now_ms =
  match
    check_cells_classified
      [ Text id; Text worktree;
        (match vcs with Some s -> Text s | None -> Null);
        (match name with Some s -> Text s | None -> Null) ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db project_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ project_table))
      | Some t -> (
          match project_get_classified db id with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun row ->
                  match project_row_of_cells row with
                  | Some r when r.pr_id = id ->
                      project_cells
                        { r with pr_vcs = vcs; pr_updated = now_ms }
                  | _ -> row)
              |> Result.map (fun () -> ())
          | Ok None ->
              insert_classified db project_table
                (project_cells
                   { pr_id = id; pr_worktree = worktree; pr_vcs = vcs;
                     pr_name = name; pr_icon_url = None;
                     pr_icon_url_override = None; pr_icon_color = None;
                     pr_created = now_ms; pr_updated = now_ms;
                     pr_initialized = None; pr_active = now_ms;
                     pr_archived = None; pr_sandboxes = "[]";
                     pr_commands = None })))

let project_ensure_classified db ~id ~worktree ~now_ms =
  project_insert_ignore_classified db
    { pr_id = id; pr_worktree = worktree; pr_vcs = None;
      pr_name = None; pr_icon_url = None; pr_icon_url_override = None;
      pr_icon_color = None; pr_created = now_ms; pr_updated = now_ms;
      pr_initialized = None; pr_active = 0L; pr_archived = None;
      pr_sandboxes = "[]"; pr_commands = None }

let project_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db project_table (fun row ->
         match row with Text k :: _ -> k = id | _ -> false))

let project_delete db id =
  Result.map_error classified_error_to_string
    (project_delete_classified db id)



let workspace_init db =
  match create_table db workspace_table workspace_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db workspace_table <> None -> Ok ()
  | Error _ as e -> e

type workspace_row = {
  ws_id : string;
  ws_provider : string;
  ws_binding : string option;
  ws_created_at : int64;
  ws_last_used_at : int64;
}

let workspace_cells r =
  [ Text r.ws_id; Text r.ws_provider;
    (match r.ws_binding with Some s -> Text s | None -> Null);
    Int r.ws_created_at; Int r.ws_last_used_at ]

let workspace_row_of_cells = function
  | [ Text id; Text provider; binding; Int created; Int last_used ] ->
      Some
        { ws_id = id; ws_provider = provider;
          ws_binding =
            (match binding with Text s -> Some s | _ -> None);
          ws_created_at = created; ws_last_used_at = last_used }
  | _ -> None

(* Phase 89: classified twins for the structure/identity
   domain getters (workspace / project_directory / worktree /
   space / credential / env_secret), same pattern as phase
   88: kind at the raise site, historical forms swallow
   exactly as before, missing rows stay [Ok None] / [Ok []].
   A corrupt credential/env_secret table no longer reads as
   "no such credential". *)
let workspace_all_classified db =
  Result.map
    (List.filter_map workspace_row_of_cells)
    (select_all_classified db workspace_table)

let workspace_all db =
  match workspace_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let workspace_get_classified db id =
  keyed_first_classified db workspace_table "id" (Text id)
    (fun cells ->
      match workspace_row_of_cells cells with
      | Some r when r.ws_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.ws_id = id))
        (workspace_all_classified db))

let workspace_get db id =
  match workspace_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* Insert or replace by id, preserving row position; created_at
   of an existing row is kept (only provider/binding/last_used
   move), matching an ON CONFLICT(id) DO UPDATE of those. *)
let workspace_upsert db row =
  match check_cells (workspace_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db workspace_table with
      | None -> Error ("no such table: " ^ workspace_table)
      | Some t -> (
          match workspace_get db row.ws_id with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match workspace_row_of_cells cells with
                  | Some r when r.ws_id = row.ws_id ->
                      workspace_cells
                        { row with ws_created_at = old.ws_created_at }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db workspace_table (workspace_cells row)))

let workspace_touch db id now_ms =
  match workspace_get db id with
  | None -> Ok false
  | Some row ->
      Result.map (fun () -> true)
        (workspace_upsert db { row with ws_last_used_at = now_ms })

(* Phase 100: classified twins for the workspace /
   project_directory / worktree / space writes (the write
   side of the phase-89 getter group).  Nine plain writes
   probe through a swallowing getter and blind-insert a
   duplicate PK row on a corrupt segment (workspace upsert,
   project_directory upsert/insert_ignore, worktree create,
   space upsert/insert_ignore/set_value/upsert_batch);
   workspace_touch answers [Ok false] for an existing row;
   the deletes and space_purge_tombstones answer corrupt /
   io refusals as indistinguishable bare strings.  On a
   deleted base the FK-less workspace/space writes still
   blind-insert, while project_directory/worktree are only
   stopped by the FK parent read.  The twins probe through
   the classified getters and refuse on a failed read,
   writing nothing; kind at the raise site, historical
   message verbatim.  Plain forms keep their exact
   historical behaviour, swallowing included; the three
   deletes (no swallow) become the twins' string wrappers. *)
let workspace_upsert_classified db row =
  match check_cells_classified (workspace_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db workspace_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ workspace_table))
      | Some t -> (
          match workspace_get_classified db row.ws_id with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match workspace_row_of_cells cells with
                  | Some r when r.ws_id = row.ws_id ->
                      workspace_cells
                        { row with ws_created_at = old.ws_created_at }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | Ok None -> insert_classified db workspace_table (workspace_cells row)))

let workspace_touch_classified db id now_ms =
  match workspace_get_classified db id with
  | Error _ as e -> e
  | Ok None -> Ok false
  | Ok (Some row) ->
      Result.map (fun () -> true)
        (workspace_upsert_classified db { row with ws_last_used_at = now_ms })

let workspace_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db workspace_table (fun row ->
         match row with Text k :: _ -> k = id | _ -> false))

let workspace_delete db id =
  Result.map_error classified_error_to_string
    (workspace_delete_classified db id)

(* ---- project_directory / worktree / space semantics (phase 11) ----

   project_directory(5) and worktree(4): PK (project_id,
   directory), FK to project ON DELETE CASCADE in sqlite.  The
   cascade is enforced at the raw row layer since phase 24,
   and sqlite FK parent checks cannot see a duck project row.
   space(4): PK (space, key), no FK; meta rows live in the
   empty space at revision 0 (epoch / floor:<space>). *)



let project_directory_init db =
  match
    create_table db project_directory_table project_directory_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db project_directory_table <> None -> Ok ()
  | Error _ as e -> e

type project_directory_row = {
  pd_project_id : string;
  pd_directory : string;
  pd_type : string option;
  pd_strategy : string option;
  pd_created : int64;
}

let project_directory_cells r =
  let text = function Some s -> Text s | None -> Null in
  [ Text r.pd_project_id; Text r.pd_directory; text r.pd_type;
    text r.pd_strategy; Int r.pd_created ]

let project_directory_row_of_cells = function
  | [ Text project_id; Text directory; type_; strategy; Int created ] ->
      let text = function Text s -> Some s | _ -> None in
      Some
        { pd_project_id = project_id; pd_directory = directory;
          pd_type = text type_; pd_strategy = text strategy;
          pd_created = created }
  | _ -> None

let project_directory_all_classified db =
  Result.map
    (List.filter_map project_directory_row_of_cells)
    (select_all_classified db project_directory_table)

let project_directory_all db =
  match project_directory_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* time_created DESC, directory ASC (same order as worktree list) *)
let project_directory_list_classified db project_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.pd_project_id = project_id)
      |> List.sort (fun a b ->
             match Int64.compare b.pd_created a.pd_created with
             | 0 -> String.compare a.pd_directory b.pd_directory
             | n -> n))
    (keyed_list_classified db project_directory_table "project_id"
       (Text project_id) project_directory_row_of_cells
       (fun () -> project_directory_all_classified db))

let project_directory_list db project_id =
  match project_directory_list_classified db project_id with
  | Ok rows -> rows
  | Error _ -> []

let project_directory_get_classified db project_id directory =
  keyed_first_classified db project_directory_table "project_id"
    (Text project_id)
    (fun cells ->
      match project_directory_row_of_cells cells with
      | Some r
        when r.pd_project_id = project_id
             && r.pd_directory = directory ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r ->
             r.pd_project_id = project_id
             && r.pd_directory = directory))
        (project_directory_all_classified db))

let project_directory_get db project_id directory =
  match project_directory_get_classified db project_id directory with
  | Ok v -> v
  | Error _ -> None

(* Insert, or on PK conflict update type+strategy only
   (time_created keeps the first write). *)
let project_directory_upsert db row =
  match check_cells (project_directory_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db project_directory_table with
      | None -> Error ("no such table: " ^ project_directory_table)
      | Some t -> (
          match
            project_directory_get db row.pd_project_id row.pd_directory
          with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match project_directory_row_of_cells cells with
                  | Some r
                    when r.pd_project_id = row.pd_project_id
                         && r.pd_directory = row.pd_directory ->
                      project_directory_cells
                        { row with pd_created = old.pd_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db project_directory_table
                (project_directory_cells row)))

(* INSERT OR IGNORE by PK: existing row is a no-op. *)
let project_directory_insert_ignore db row =
  match check_cells (project_directory_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if
        project_directory_get db row.pd_project_id row.pd_directory
        <> None
      then Ok ()
      else
        insert db project_directory_table
          (project_directory_cells row)

let project_directory_upsert_classified db row =
  match check_cells_classified (project_directory_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db project_directory_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ project_directory_table))
      | Some t -> (
          match
            project_directory_get_classified db row.pd_project_id
              row.pd_directory
          with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match project_directory_row_of_cells cells with
                  | Some r
                    when r.pd_project_id = row.pd_project_id
                         && r.pd_directory = row.pd_directory ->
                      project_directory_cells
                        { row with pd_created = old.pd_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | Ok None ->
              insert_classified db project_directory_table
                (project_directory_cells row)))

let project_directory_insert_ignore_classified db row =
  match check_cells_classified (project_directory_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match
        project_directory_get_classified db row.pd_project_id
          row.pd_directory
      with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None ->
          insert_classified db project_directory_table
            (project_directory_cells row))

let project_directory_delete_classified db project_id directory =
  Result.map (fun n -> n > 0)
    (delete_where_classified db project_directory_table (fun row ->
         match project_directory_row_of_cells row with
         | Some r ->
             r.pd_project_id = project_id
             && r.pd_directory = directory
         | None -> false))

let project_directory_delete db project_id directory =
  Result.map_error classified_error_to_string
    (project_directory_delete_classified db project_id directory)



let worktree_init db =
  match create_table db worktree_table worktree_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db worktree_table <> None -> Ok ()
  | Error _ as e -> e

type worktree_row = {
  wt_project_id : string;
  wt_directory : string;
  wt_strategy : string option;
  wt_created : int64;
}

let worktree_cells r =
  [ Text r.wt_project_id; Text r.wt_directory;
    (match r.wt_strategy with Some s -> Text s | None -> Null);
    Int r.wt_created ]

let worktree_row_of_cells = function
  | [ Text project_id; Text directory; strategy; Int created ] ->
      Some
        { wt_project_id = project_id; wt_directory = directory;
          wt_strategy =
            (match strategy with Text s -> Some s | _ -> None);
          wt_created = created }
  | _ -> None

let worktree_all_classified db =
  Result.map
    (List.filter_map worktree_row_of_cells)
    (select_all_classified db worktree_table)

let worktree_all db =
  match worktree_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* ops.list order: time_created DESC, directory ASC *)
let worktree_list_classified db project_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.wt_project_id = project_id)
      |> List.sort (fun a b ->
             match Int64.compare b.wt_created a.wt_created with
             | 0 -> String.compare a.wt_directory b.wt_directory
             | n -> n))
    (keyed_list_classified db worktree_table "project_id"
       (Text project_id) worktree_row_of_cells
       (fun () -> worktree_all_classified db))

let worktree_list db project_id =
  match worktree_list_classified db project_id with
  | Ok rows -> rows
  | Error _ -> []

let worktree_find_classified db project_id directory =
  keyed_first_classified db worktree_table "project_id"
    (Text project_id)
    (fun cells ->
      match worktree_row_of_cells cells with
      | Some r
        when r.wt_project_id = project_id
             && r.wt_directory = directory ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r ->
             r.wt_project_id = project_id
             && r.wt_directory = directory))
        (worktree_all_classified db))

let worktree_find db project_id directory =
  match worktree_find_classified db project_id directory with
  | Ok v -> v
  | Error _ -> None

(* ops.create: insert; on conflict update strategy only
   (time_created kept).  Without [replace] the update lands
   only when a strategy is supplied and the stored strategy
   IS NULL; a strategy-less rediscovery never updates.
   Returns whether a row was inserted or updated. *)
let worktree_create db ~project_id ~directory ~strategy ~replace
    ~now_ms =
  let row =
    { wt_project_id = project_id; wt_directory = directory;
      wt_strategy = strategy; wt_created = now_ms }
  in
  match check_cells (worktree_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db worktree_table with
      | None -> Error ("no such table: " ^ worktree_table)
      | Some t -> (
          match worktree_find db project_id directory with
          | None ->
              Result.map (fun () -> true)
                (insert db worktree_table (worktree_cells row))
          | Some old ->
              let lands =
                replace
                || (strategy <> None && old.wt_strategy = None)
              in
              if not lands then Ok false
              else begin
                map_rows_journal db t (fun cells ->
                    match worktree_row_of_cells cells with
                    | Some r
                      when r.wt_project_id = project_id
                           && r.wt_directory = directory ->
                        worktree_cells { r with wt_strategy = strategy }
                    | _ -> cells)
                |> Result.map (fun () -> true)
              end))

let worktree_create_classified db ~project_id ~directory ~strategy
    ~replace ~now_ms =
  let row =
    { wt_project_id = project_id; wt_directory = directory;
      wt_strategy = strategy; wt_created = now_ms }
  in
  match check_cells_classified (worktree_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db worktree_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ worktree_table))
      | Some t -> (
          match worktree_find_classified db project_id directory with
          | Error _ as e -> e
          | Ok None ->
              Result.map (fun () -> true)
                (insert_classified db worktree_table (worktree_cells row))
          | Ok (Some old) ->
              let lands =
                replace
                || (strategy <> None && old.wt_strategy = None)
              in
              if not lands then Ok false
              else begin
                map_rows_journal_classified db t (fun cells ->
                    match worktree_row_of_cells cells with
                    | Some r
                      when r.wt_project_id = project_id
                           && r.wt_directory = directory ->
                        worktree_cells { r with wt_strategy = strategy }
                    | _ -> cells)
                |> Result.map (fun () -> true)
              end))

let worktree_delete_classified db project_id directory =
  Result.map (fun n -> n > 0)
    (delete_where_classified db worktree_table (fun row ->
         match worktree_row_of_cells row with
         | Some r ->
             r.wt_project_id = project_id
             && r.wt_directory = directory
         | None -> false))

let worktree_delete db project_id directory =
  Result.map_error classified_error_to_string
    (worktree_delete_classified db project_id directory)



let space_init db =
  match create_table db space_table space_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db space_table <> None -> Ok ()
  | Error _ as e -> e

type space_row = {
  sp_space : string;
  sp_key : string;
  sp_value : string option;
  sp_revision : int64;
}

let space_cells r =
  [ Text r.sp_space; Text r.sp_key;
    (match r.sp_value with Some s -> Text s | None -> Null);
    Int r.sp_revision ]

let space_row_of_cells = function
  | [ Text space; Text key; value; Int revision ] ->
      Some
        { sp_space = space; sp_key = key;
          sp_value =
            (match value with Text s -> Some s | _ -> None);
          sp_revision = revision }
  | _ -> None

let space_all_classified db =
  Result.map
    (List.filter_map space_row_of_cells)
    (select_all_classified db space_table)

let space_all db =
  match space_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let space_get_classified db space key =
  keyed_first_classified db space_table "key" (Text key)
    (fun cells ->
      match space_row_of_cells cells with
      | Some r when r.sp_space = space && r.sp_key = key -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.sp_space = space && r.sp_key = key))
        (space_all_classified db))

let space_get db space key =
  match space_get_classified db space key with
  | Ok v -> v
  | Error _ -> None

(* Meta rows (space = ""), insertion order. *)
let space_meta_rows_classified db =
  keyed_list_classified db space_table "space" (Text "")
    space_row_of_cells
    (fun () ->
      Result.map
        (List.filter (fun r -> r.sp_space = ""))
        (space_all_classified db))

let space_meta_rows db =
  match space_meta_rows_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Data rows (space <> ""), ORDER BY space, revision. *)
let space_data_rows_classified db =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.sp_space <> "")
      |> List.sort (fun a b ->
             match String.compare a.sp_space b.sp_space with
             | 0 -> Int64.compare a.sp_revision b.sp_revision
             | n -> n))
    (space_all_classified db)

let space_data_rows db =
  match space_data_rows_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* ON CONFLICT(space, key) DO UPDATE SET value, revision;
   row position preserved. *)
let space_upsert db row =
  match check_cells (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None -> Error ("no such table: " ^ space_table)
      | Some t -> (
          match space_get db row.sp_space row.sp_key with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match space_row_of_cells cells with
                  | Some r
                    when r.sp_space = row.sp_space
                         && r.sp_key = row.sp_key ->
                      space_cells row
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db space_table (space_cells row)))

(* Batch upsert (SpaceRows.write transaction): every row is
   bound-checked before any row moves, so a rejected batch
   writes nothing. *)
let space_upsert_batch db rows =
  let rec check = function
    | [] -> Ok ()
    | row :: rest -> (
        match check_cells (space_cells row) with
        | Error _ as e -> e
        | Ok () -> check rest)
  in
  match check rows with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None -> Error ("no such table: " ^ space_table)
      | Some t ->
          (* row bound too: count distinct new PKs up front *)
          let new_keys =
            List.fold_left
              (fun acc row ->
                if
                  space_get db row.sp_space row.sp_key <> None
                  || List.mem (row.sp_space, row.sp_key) acc
                then acc
                else (row.sp_space, row.sp_key) :: acc)
              [] rows
          in
          if t.row_count + List.length new_keys > max_rows then
            Error ("over " ^ string_of_int max_rows ^ " rows")
          else
            List.fold_left
              (fun acc row ->
                match acc with
                | Error _ as e -> e
                | Ok () -> space_upsert db row)
              (Ok ()) rows)

(* ON CONFLICT(space, key) DO NOTHING (epoch claim). *)
let space_insert_ignore db row =
  match check_cells (space_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if space_get db row.sp_space row.sp_key <> None then Ok ()
      else insert db space_table (space_cells row)

(* ON CONFLICT(space, key) DO UPDATE SET value only (epoch /
   floor meta rows: revision stays as first written). *)
let space_set_value db ~space ~key ~value =
  let row =
    { sp_space = space; sp_key = key; sp_value = value;
      sp_revision = 0L }
  in
  match check_cells (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None -> Error ("no such table: " ^ space_table)
      | Some t -> (
          match space_get db space key with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match space_row_of_cells cells with
                  | Some r when r.sp_space = space && r.sp_key = key ->
                      space_cells { r with sp_value = value }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db space_table (space_cells row)))

(* SpaceRows.purge: delete tombstones (value IS NULL) at or
   below [highest] in [space], and upsert the floor meta row
   (value only) in the same call.  Returns rows deleted. *)
let space_purge_tombstones db ~space ~highest =
  match
    delete_where db space_table (fun row ->
        match space_row_of_cells row with
        | Some r ->
            r.sp_space = space && r.sp_value = None
            && r.sp_revision <= highest
        | None -> false)
  with
  | Error _ as e -> e
  | Ok deleted -> (
      match
        space_set_value db ~space:"" ~key:("floor:" ^ space)
          ~value:(Some (Int64.to_string highest))
      with
      | Ok () -> Ok deleted
      | Error _ as e -> e)

(* Phase 100 space twins: the batch twin resolves every
   row's existence through the classified getter before
   any row moves (the plain batch counts existing rows as
   new on a failed read, then blind-inserts each), and
   the purge twin classifies both the tombstone delete
   and the floor write. *)
let space_upsert_classified db row =
  match check_cells_classified (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ space_table))
      | Some t -> (
          match space_get_classified db row.sp_space row.sp_key with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match space_row_of_cells cells with
                  | Some r
                    when r.sp_space = row.sp_space
                         && r.sp_key = row.sp_key ->
                      space_cells row
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | Ok None -> insert_classified db space_table (space_cells row)))

let space_upsert_batch_classified db rows =
  let rec check = function
    | [] -> Ok ()
    | row :: rest -> (
        match check_cells_classified (space_cells row) with
        | Error _ as e -> e
        | Ok () -> check rest)
  in
  match check rows with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ space_table))
      | Some t -> (
          let rec count_new acc = function
            | [] -> Ok acc
            | row :: rest -> (
                match space_get_classified db row.sp_space row.sp_key with
                | Error _ as e -> e
                | Ok (Some _) -> count_new acc rest
                | Ok None ->
                    if List.mem (row.sp_space, row.sp_key) acc then
                      count_new acc rest
                    else
                      count_new ((row.sp_space, row.sp_key) :: acc) rest)
          in
          match count_new [] rows with
          | Error _ as e -> e
          | Ok new_keys ->
              if t.row_count + List.length new_keys > max_rows then
                Error
                  (classified Other_error
                     ("over " ^ string_of_int max_rows ^ " rows"))
              else
                List.fold_left
                  (fun acc row ->
                    match acc with
                    | Error _ as e -> e
                    | Ok () -> space_upsert_classified db row)
                  (Ok ()) rows))

let space_insert_ignore_classified db row =
  match check_cells_classified (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match space_get_classified db row.sp_space row.sp_key with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None -> insert_classified db space_table (space_cells row))

let space_set_value_classified db ~space ~key ~value =
  let row =
    { sp_space = space; sp_key = key; sp_value = value;
      sp_revision = 0L }
  in
  match check_cells_classified (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ space_table))
      | Some t -> (
          match space_get_classified db space key with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match space_row_of_cells cells with
                  | Some r when r.sp_space = space && r.sp_key = key ->
                      space_cells { r with sp_value = value }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | Ok None -> insert_classified db space_table (space_cells row)))

let space_purge_tombstones_classified db ~space ~highest =
  match
    delete_where_classified db space_table (fun row ->
        match space_row_of_cells row with
        | Some r ->
            r.sp_space = space && r.sp_value = None
            && r.sp_revision <= highest
        | None -> false)
  with
  | Error _ as e -> e
  | Ok deleted -> (
      match
        space_set_value_classified db ~space:"" ~key:("floor:" ^ space)
          ~value:(Some (Int64.to_string highest))
      with
      | Ok () -> Ok deleted
      | Error _ as e -> e)

(* ---- instruction_entry (phase 12) ---- *)



let instruction_entry_init db =
  match
    create_table db instruction_entry_table instruction_entry_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db instruction_entry_table <> None -> Ok ()
  | Error _ as e -> e

type instruction_entry_row = {
  ie_session_id : string;
  ie_key : string;
  ie_value : string option;
  ie_removed : bool;
  ie_created : int64;
  ie_updated : int64;
}

let instruction_entry_cells r =
  [ Text r.ie_session_id; Text r.ie_key;
    (match r.ie_value with Some s -> Text s | None -> Null);
    Int (if r.ie_removed then 1L else 0L); Int r.ie_created;
    Int r.ie_updated ]

let instruction_entry_row_of_cells = function
  | [ Text session_id; Text key; value; Int removed; Int created;
      Int updated ] ->
      Some
        { ie_session_id = session_id; ie_key = key;
          ie_value =
            (match value with Text s -> Some s | _ -> None);
          ie_removed = removed <> 0L; ie_created = created;
          ie_updated = updated }
  | _ -> None

(* Phase 90: classified twins for the instruction / inbox /
   job / event domain getters, same pattern as phase 88/89:
   kind at the raise site, historical forms swallow exactly
   as before, missing rows stay [Ok None] / [Ok []].  A
   corrupt instruction table no longer reads as "no
   instructions", a corrupt inbox as "no queued messages",
   a corrupt job table as "no such job" (re-run risk), a
   corrupt event log as "no events" (replay divergence). *)
let instruction_entry_all_classified db =
  Result.map
    (List.filter_map instruction_entry_row_of_cells)
    (select_all_classified db instruction_entry_table)

let instruction_entry_all db =
  match instruction_entry_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let instruction_entry_list_classified db session_id =
  keyed_list_classified db instruction_entry_table "session_id"
    (Text session_id) instruction_entry_row_of_cells
    (fun () ->
      Result.map
        (List.filter (fun r -> r.ie_session_id = session_id))
        (instruction_entry_all_classified db))

let instruction_entry_list db session_id =
  match instruction_entry_list_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

let instruction_entry_get_classified db session_id key =
  keyed_first_classified db instruction_entry_table "session_id"
    (Text session_id)
    (fun cells ->
      match instruction_entry_row_of_cells cells with
      | Some r when r.ie_session_id = session_id && r.ie_key = key ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r -> r.ie_session_id = session_id && r.ie_key = key))
        (instruction_entry_all_classified db))

let instruction_entry_get db session_id key =
  match instruction_entry_get_classified db session_id key with
  | Ok v -> v
  | Error _ -> None

(* ON CONFLICT(session_id, key) DO UPDATE SET value, removed,
   time_updated (time_created keeps the first write). *)
let instruction_entry_upsert db row =
  match check_cells (instruction_entry_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_entry_table with
      | None -> Error ("no such table: " ^ instruction_entry_table)
      | Some t -> (
          match
            instruction_entry_get db row.ie_session_id row.ie_key
          with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match instruction_entry_row_of_cells cells with
                  | Some r
                    when r.ie_session_id = row.ie_session_id
                         && r.ie_key = row.ie_key ->
                      instruction_entry_cells
                        { row with ie_created = old.ie_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db instruction_entry_table
                (instruction_entry_cells row)))

let instruction_entry_insert_ignore db row =
  match check_cells (instruction_entry_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if instruction_entry_get db row.ie_session_id row.ie_key <> None
      then Ok ()
      else
        insert db instruction_entry_table
          (instruction_entry_cells row)

(* Phase 96: classified twins for the instruction domain
   writes (instruction_entry / instruction_state /
   instruction_blob).  Six of the plain writes swallow
   their internal getter: on a corrupt entry table
   [instruction_entry_copy_session] copies 0 rows and
   reports [Ok] (fork seed silently empty), upsert /
   insert_ignore insert a duplicate (session_id, key)
   row (200 -> 201, time_created reset), state
   save_current / insert_ignore duplicate the session
   row (epoch/initial reset shape), and blob_put
   duplicates the hash row.  The twins refuse on the
   classified internal reads (kind at the raise site,
   historical message verbatim) and write nothing.  The
   plain forms keep their exact historical behaviour,
   swallowing included -- the twins are the safe shape. *)
let instruction_entry_upsert_classified db row =
  match check_cells_classified (instruction_entry_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_entry_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ instruction_entry_table))
      | Some t -> (
          match
            instruction_entry_get_classified db row.ie_session_id
              row.ie_key
          with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match instruction_entry_row_of_cells cells with
                  | Some r
                    when r.ie_session_id = row.ie_session_id
                         && r.ie_key = row.ie_key ->
                      instruction_entry_cells
                        { row with ie_created = old.ie_created }
                  | _ -> cells)
          | Ok None ->
              insert_classified db instruction_entry_table
                (instruction_entry_cells row)))

let instruction_entry_insert_ignore_classified db row =
  match check_cells_classified (instruction_entry_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match
        instruction_entry_get_classified db row.ie_session_id
          row.ie_key
      with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None ->
          insert_classified db instruction_entry_table
            (instruction_entry_cells row))

(* Fork seeding: INSERT OR IGNORE ... SELECT parent rows, with
   fresh created/updated stamps.  Every row is bound-checked
   before any row moves. *)
let instruction_entry_copy_session db ~parent_id ~child_id ~now_ms =
  let rows =
    List.map
      (fun r ->
        { r with ie_session_id = child_id; ie_created = now_ms;
          ie_updated = now_ms })
      (instruction_entry_list db parent_id)
  in
  let rec check = function
    | [] -> Ok ()
    | row :: rest -> (
        match check_cells (instruction_entry_cells row) with
        | Error _ as e -> e
        | Ok () -> check rest)
  in
  match check rows with
  | Error _ as e -> e
  | Ok () ->
      List.fold_left
        (fun acc row ->
          match acc with
          | Error _ as e -> e
          | Ok () -> instruction_entry_insert_ignore db row)
        (Ok ()) rows

let instruction_entry_copy_session_classified db ~parent_id
    ~child_id ~now_ms =
  match instruction_entry_list_classified db parent_id with
  | Error _ as e -> e
  | Ok parent_rows ->
      let rows =
        List.map
          (fun r ->
            { r with ie_session_id = child_id; ie_created = now_ms;
              ie_updated = now_ms })
          parent_rows
      in
      let rec check = function
        | [] -> Ok ()
        | row :: rest -> (
            match
              check_cells_classified (instruction_entry_cells row)
            with
            | Error _ as e -> e
            | Ok () -> check rest)
      in
      (match check rows with
       | Error _ as e -> e
       | Ok () ->
           List.fold_left
             (fun acc row ->
               match acc with
               | Error _ as e -> e
               | Ok () ->
                   instruction_entry_insert_ignore_classified db row)
             (Ok ()) rows)

let instruction_entry_delete_session_classified db session_id =
  delete_where_classified db instruction_entry_table (fun row ->
      match instruction_entry_row_of_cells row with
      | Some r -> r.ie_session_id = session_id
      | None -> false)

let instruction_entry_delete_session db session_id =
  Result.map_error classified_error_to_string
    (instruction_entry_delete_session_classified db session_id)

(* ---- instruction_state (phase 12) ---- *)



let instruction_state_init db =
  match
    create_table db instruction_state_table instruction_state_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db instruction_state_table <> None -> Ok ()
  | Error _ as e -> e

type instruction_state_row = {
  is_session_id : string;
  is_epoch_start : int;
  is_through_seq : int;
  is_initial : string;
  is_current : string;
}

let instruction_state_cells r =
  [ Text r.is_session_id; Int (Int64.of_int r.is_epoch_start);
    Int (Int64.of_int r.is_through_seq); Text r.is_initial;
    Text r.is_current ]

let instruction_state_row_of_cells = function
  | [ Text session_id; Int epoch; Int through; Text initial;
      Text current ] ->
      Some
        { is_session_id = session_id;
          is_epoch_start = Int64.to_int epoch;
          is_through_seq = Int64.to_int through;
          is_initial = initial; is_current = current }
  | _ -> None

let instruction_state_all_classified db =
  Result.map
    (List.filter_map instruction_state_row_of_cells)
    (select_all_classified db instruction_state_table)

let instruction_state_all db =
  match instruction_state_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let instruction_state_get_classified db session_id =
  keyed_first_classified db instruction_state_table "session_id"
    (Text session_id)
    (fun cells ->
      match instruction_state_row_of_cells cells with
      | Some r when r.is_session_id = session_id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.is_session_id = session_id))
        (instruction_state_all_classified db))

let instruction_state_get db session_id =
  match instruction_state_get_classified db session_id with
  | Ok v -> v
  | Error _ -> None

(* instruction_values_save upsert: first insert seeds epoch 0 and
   initial = current; conflict updates current_values only. *)
let instruction_state_save_current db session_id current =
  let row =
    { is_session_id = session_id; is_epoch_start = 0;
      is_through_seq = 0; is_initial = current; is_current = current }
  in
  match check_cells (instruction_state_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_state_table with
      | None -> Error ("no such table: " ^ instruction_state_table)
      | Some t -> (
          match instruction_state_get db session_id with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match instruction_state_row_of_cells cells with
                  | Some r when r.is_session_id = session_id ->
                      instruction_state_cells
                        { r with is_current = current }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db instruction_state_table
                (instruction_state_cells row)))

(* advanceEpoch: epoch/through move, initial := current; no row
   is a no-op. *)
let instruction_state_save_current_classified db session_id current =
  let row =
    { is_session_id = session_id; is_epoch_start = 0;
      is_through_seq = 0; is_initial = current; is_current = current }
  in
  match check_cells_classified (instruction_state_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_state_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ instruction_state_table))
      | Some t -> (
          match instruction_state_get_classified db session_id with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match instruction_state_row_of_cells cells with
                  | Some r when r.is_session_id = session_id ->
                      instruction_state_cells
                        { r with is_current = current }
                  | _ -> cells)
          | Ok None ->
              insert_classified db instruction_state_table
                (instruction_state_cells row)))

let instruction_state_advance_classified db session_id epoch_start =
  match find_table db instruction_state_table with
  | None ->
      Error
        (classified Other_error
           ("no such table: " ^ instruction_state_table))
  | Some t ->
      map_rows_journal_classified db t (fun cells ->
          match instruction_state_row_of_cells cells with
          | Some r when r.is_session_id = session_id ->
              instruction_state_cells
                { r with is_epoch_start = epoch_start;
                  is_through_seq = epoch_start;
                  is_initial = r.is_current }
          | _ -> cells)

let instruction_state_advance db session_id epoch_start =
  Result.map_error classified_error_to_string
    (instruction_state_advance_classified db session_id epoch_start)

let instruction_state_insert_ignore db row =
  match check_cells (instruction_state_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if instruction_state_get db row.is_session_id <> None then Ok ()
      else
        insert db instruction_state_table
          (instruction_state_cells row)

let instruction_state_insert_ignore_classified db row =
  match check_cells_classified (instruction_state_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match instruction_state_get_classified db row.is_session_id with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None ->
          insert_classified db instruction_state_table
            (instruction_state_cells row))

let instruction_state_delete_session_classified db session_id =
  delete_where_classified db instruction_state_table (fun row ->
      match instruction_state_row_of_cells row with
      | Some r -> r.is_session_id = session_id
      | None -> false)

let instruction_state_delete_session db session_id =
  Result.map_error classified_error_to_string
    (instruction_state_delete_session_classified db session_id)

(* ---- session_inbox (phase 12) ---- *)



let session_inbox_init db =
  match create_table db session_inbox_table session_inbox_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db session_inbox_table <> None -> Ok ()
  | Error _ as e -> e

type session_inbox_row = {
  si_id : string;
  si_session_id : string;
  si_type : string;
  si_payload : string;
  si_delivery : string;
  si_wake : bool;
  si_enqueued_seq : int;
  si_created : int64;
}

let session_inbox_cells r =
  [ Text r.si_id; Text r.si_session_id; Text r.si_type;
    Text r.si_payload; Text r.si_delivery;
    Int (if r.si_wake then 1L else 0L);
    Int (Int64.of_int r.si_enqueued_seq); Int r.si_created ]

let session_inbox_row_of_cells = function
  | [ Text id; Text session_id; Text type_; Text payload;
      Text delivery; Int wake; Int seq; Int created ] ->
      Some
        { si_id = id; si_session_id = session_id; si_type = type_;
          si_payload = payload; si_delivery = delivery;
          si_wake = wake <> 0L; si_enqueued_seq = Int64.to_int seq;
          si_created = created }
  | _ -> None

let session_inbox_all_classified db =
  Result.map
    (List.filter_map session_inbox_row_of_cells)
    (select_all_classified db session_inbox_table)

let session_inbox_all db =
  match session_inbox_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* attach_db load order: ORDER BY enqueued_seq ASC (insertion
   order breaks ties, as the stable sort keeps it). *)
let session_inbox_list_classified db =
  Result.map
    (List.stable_sort
       (fun a b -> compare a.si_enqueued_seq b.si_enqueued_seq))
    (session_inbox_all_classified db)

let session_inbox_list db =
  match session_inbox_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let session_inbox_get_classified db id =
  keyed_first_classified db session_inbox_table "id" (Text id)
    (fun cells ->
      match session_inbox_row_of_cells cells with
      | Some r when r.si_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.si_id = id))
        (session_inbox_all_classified db))

let session_inbox_get db id =
  match session_inbox_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* INSERT OR IGNORE: the PK and the unique
   (session_id, enqueued_seq) index both ignore on conflict. *)
let session_inbox_insert_ignore db row =
  match check_cells (session_inbox_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if
        List.exists
          (fun r ->
            r.si_id = row.si_id
            || (r.si_session_id = row.si_session_id
               && r.si_enqueued_seq = row.si_enqueued_seq))
          (session_inbox_all db)
      then Ok ()
      else insert db session_inbox_table (session_inbox_cells row)

(* Phase 102: classified twins for the session_inbox /
   job writes.  Four plain writes swallow the internal
   read failure and act on it: session_inbox_insert_ignore
   probes through the swallowing [session_inbox_all], so a
   corrupt segment reads as an empty inbox and an existing
   id / (session_id, enqueued_seq) pair is blind-inserted
   as a duplicate; job_insert / job_upsert probe through
   the swallowing [job_get] and blind-insert a duplicate
   notification_id (corrupt segment or deleted base alike,
   job has no FK to stop it), and job_update reports the
   failed read as [Ok false], indistinguishable from a
   genuinely absent job.  The other six answer corrupt /
   io / no-table refusals as indistinguishable bare
   strings.  The twins probe through the classified
   getters and refuse on a failed read, writing nothing;
   kind at the raise site, historical message verbatim.
   Plain forms keep their exact historical behaviour,
   swallowing included; the non-swallowing ones become
   the twins' string wrappers. *)

let session_inbox_insert_ignore_classified db row =
  match check_cells_classified (session_inbox_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match session_inbox_all_classified db with
      | Error _ as e -> e
      | Ok rows ->
          if
            List.exists
              (fun r ->
                r.si_id = row.si_id
                || (r.si_session_id = row.si_session_id
                   && r.si_enqueued_seq = row.si_enqueued_seq))
              rows
          then Ok ()
          else
            insert_classified db session_inbox_table
              (session_inbox_cells row))

let session_inbox_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db session_inbox_table (fun row ->
         match session_inbox_row_of_cells row with
         | Some r -> r.si_id = id
         | None -> false))

let session_inbox_delete db id =
  Result.map_error classified_error_to_string
    (session_inbox_delete_classified db id)

let session_inbox_set_delivery_classified db id delivery =
  match find_table db session_inbox_table with
  | None ->
      Error
        (classified Other_error
           ("no such table: " ^ session_inbox_table))
  | Some t ->
      map_rows_journal_classified db t (fun cells ->
          match session_inbox_row_of_cells cells with
          | Some r when r.si_id = id ->
              session_inbox_cells { r with si_delivery = delivery }
          | _ -> cells)

let session_inbox_set_delivery db id delivery =
  Result.map_error classified_error_to_string
    (session_inbox_set_delivery_classified db id delivery)

(* synthetic wake mark: only the session's own synthetic row. *)
let session_inbox_set_wake_classified db ~session_id ~id =
  match find_table db session_inbox_table with
  | None ->
      Error
        (classified Other_error
           ("no such table: " ^ session_inbox_table))
  | Some t ->
      map_rows_journal_classified db t (fun cells ->
          match session_inbox_row_of_cells cells with
          | Some r
            when r.si_id = id && r.si_session_id = session_id
                 && r.si_type = "synthetic" ->
              session_inbox_cells { r with si_wake = true }
          | _ -> cells)

let session_inbox_set_wake db ~session_id ~id =
  Result.map_error classified_error_to_string
    (session_inbox_set_wake_classified db ~session_id ~id)

let session_inbox_delete_session_classified db session_id =
  delete_where_classified db session_inbox_table (fun row ->
      match session_inbox_row_of_cells row with
      | Some r -> r.si_session_id = session_id
      | None -> false)

let session_inbox_delete_session db session_id =
  Result.map_error classified_error_to_string
    (session_inbox_delete_session_classified db session_id)

(* ---- instruction_blob (phase 13) ---- *)



let instruction_blob_init db =
  match
    create_table db instruction_blob_table instruction_blob_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db instruction_blob_table <> None -> Ok ()
  | Error _ as e -> e

type instruction_blob_row = {
  ib_hash : string;
  ib_value : string option;
}

let instruction_blob_cells r =
  [ Text r.ib_hash;
    (match r.ib_value with Some s -> Text s | None -> Null) ]

let instruction_blob_row_of_cells = function
  | [ Text hash; value ] ->
      Some
        { ib_hash = hash;
          ib_value =
            (match value with Text s -> Some s | _ -> None) }
  | _ -> None

let instruction_blob_all_classified db =
  Result.map
    (List.filter_map instruction_blob_row_of_cells)
    (select_all_classified db instruction_blob_table)

let instruction_blob_all db =
  match instruction_blob_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let instruction_blob_get_classified db hash =
  keyed_first_classified db instruction_blob_table "hash" (Text hash)
    (fun cells ->
      match instruction_blob_row_of_cells cells with
      | Some r when r.ib_hash = hash -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.ib_hash = hash))
        (instruction_blob_all_classified db))

let instruction_blob_get db hash =
  match instruction_blob_get_classified db hash with
  | Ok v -> v
  | Error _ -> None

(* INSERT OR REPLACE INTO instruction_blob (hash, value): the
   whole row is replaced (value may become NULL).  Row position
   is kept, unlike sqlite REPLACE's delete+insert; unobservable,
   reads are by hash only.  No FK, no session scope: blobs are
   content-addressed and shared, remove_session never deletes
   them (same as sqlite). *)
let instruction_blob_put db row =
  match check_cells (instruction_blob_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_blob_table with
      | None -> Error ("no such table: " ^ instruction_blob_table)
      | Some t -> (
          match instruction_blob_get db row.ib_hash with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match instruction_blob_row_of_cells cells with
                  | Some r when r.ib_hash = row.ib_hash ->
                      instruction_blob_cells row
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db instruction_blob_table
                (instruction_blob_cells row)))

let instruction_blob_put_classified db row =
  match check_cells_classified (instruction_blob_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_blob_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ instruction_blob_table))
      | Some t -> (
          match instruction_blob_get_classified db row.ib_hash with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match instruction_blob_row_of_cells cells with
                  | Some r when r.ib_hash = row.ib_hash ->
                      instruction_blob_cells row
                  | _ -> cells)
          | Ok None ->
              insert_classified db instruction_blob_table
                (instruction_blob_cells row)))

(* ---- job (phase 13) ----

   notification_id PK; id/session_id/kind/status/recovery NOT
   NULL; child_session_id/title/output/error nullable;
   time_created/time_updated integer NOT NULL.  The schema has
   no FK on session_id (or anywhere), so nothing cascades;
   remove_session deletes duck job rows explicitly anyway so a
   removed session leaves no job rows behind. *)



let job_init db =
  match create_table db job_table job_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db job_table <> None -> Ok ()
  | Error _ as e -> e

type job_row = {
  jb_notification_id : string;
  jb_id : string;
  jb_session_id : string;
  jb_child_session_id : string option;
  jb_kind : string;
  jb_title : string option;
  jb_status : string;
  jb_output : string option;
  jb_error : string option;
  jb_recovery : string;
  jb_created : int64;
  jb_updated : int64;
}

let job_cells r =
  let opt = function Some s -> Text s | None -> Null in
  [ Text r.jb_notification_id; Text r.jb_id; Text r.jb_session_id;
    opt r.jb_child_session_id; Text r.jb_kind; opt r.jb_title;
    Text r.jb_status; opt r.jb_output; opt r.jb_error;
    Text r.jb_recovery; Int r.jb_created; Int r.jb_updated ]

let job_row_of_cells = function
  | [ Text notification_id; Text id; Text session_id; child;
      Text kind; title; Text status; output; error; Text recovery;
      Int created; Int updated ] ->
      let opt = function Text s -> Some s | _ -> None in
      Some
        { jb_notification_id = notification_id; jb_id = id;
          jb_session_id = session_id;
          jb_child_session_id = opt child; jb_kind = kind;
          jb_title = opt title; jb_status = status;
          jb_output = opt output; jb_error = opt error;
          jb_recovery = recovery; jb_created = created;
          jb_updated = updated }
  | _ -> None

let job_all_classified db =
  Result.map (List.filter_map job_row_of_cells)
    (select_all_classified db job_table)

let job_all db =
  match job_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let job_get_classified db notification_id =
  keyed_first_classified db job_table "notification_id"
    (Text notification_id)
    (fun cells ->
      match job_row_of_cells cells with
      | Some r when r.jb_notification_id = notification_id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r -> r.jb_notification_id = notification_id))
        (job_all_classified db))

let job_get db notification_id =
  match job_get_classified db notification_id with
  | Ok v -> v
  | Error _ -> None

(* No existing caller defines a list order (background jobs are
   in-memory only); the wiring point defines time_created ASC,
   notification_id ASC, same ORDER BY on the sqlite path. *)
let job_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.jb_session_id = session_id)
      |> List.sort (fun a b ->
             match Int64.compare a.jb_created b.jb_created with
             | 0 ->
                 String.compare a.jb_notification_id
                   b.jb_notification_id
             | n -> n))
    (keyed_list_classified db job_table "session_id" (Text session_id)
       job_row_of_cells
       (fun () -> job_all_classified db))

let job_list_session db session_id =
  match job_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

(* Plain INSERT: a duplicate notification_id is an honest
   error, like sqlite's UNIQUE constraint failure. *)
let job_insert db row =
  match check_cells (job_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if job_get db row.jb_notification_id <> None then
        Error
          ("UNIQUE constraint failed: job.notification_id: "
          ^ row.jb_notification_id)
      else insert db job_table (job_cells row)

(* ON CONFLICT(notification_id) DO UPDATE of every column
   except the PK and time_created (first write wins). *)
let job_upsert db row =
  match check_cells (job_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db job_table with
      | None -> Error ("no such table: " ^ job_table)
      | Some t -> (
          match job_get db row.jb_notification_id with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match job_row_of_cells cells with
                  | Some r
                    when r.jb_notification_id
                         = row.jb_notification_id ->
                      job_cells { row with jb_created = old.jb_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db job_table (job_cells row)))

(* UPDATE job SET status/output/error/time_updated WHERE
   notification_id: output/error are full new values (None
   clears).  Returns whether a row matched. *)
let job_update db notification_id ~status ~output ~error ~now_ms =
  let probe =
    [ Text status;
      (match output with Some s -> Text s | None -> Null);
      (match error with Some s -> Text s | None -> Null) ]
  in
  match check_cells probe with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db job_table with
      | None -> Error ("no such table: " ^ job_table)
      | Some t ->
          let matched = job_get db notification_id <> None in
          if not matched then Ok false
          else
            map_rows_journal db t (fun cells ->
                match job_row_of_cells cells with
                | Some r
                  when r.jb_notification_id = notification_id ->
                    job_cells
                      { r with jb_status = status;
                        jb_output = output; jb_error = error;
                        jb_updated = now_ms }
                | _ -> cells)
            |> Result.map (fun () -> matched))

(* Phase 102 twins (see the session_inbox note above). *)
let job_insert_classified db row =
  match check_cells_classified (job_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match job_get_classified db row.jb_notification_id with
      | Error _ as e -> e
      | Ok (Some _) ->
          Error
            (classified Other_error
               ("UNIQUE constraint failed: job.notification_id: "
               ^ row.jb_notification_id))
      | Ok None -> insert_classified db job_table (job_cells row))

let job_upsert_classified db row =
  match check_cells_classified (job_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db job_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ job_table))
      | Some t -> (
          match job_get_classified db row.jb_notification_id with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match job_row_of_cells cells with
                  | Some r
                    when r.jb_notification_id
                         = row.jb_notification_id ->
                      job_cells { row with jb_created = old.jb_created }
                  | _ -> cells)
          | Ok None -> insert_classified db job_table (job_cells row)))

let job_update_classified db notification_id ~status ~output ~error
    ~now_ms =
  let probe =
    [ Text status;
      (match output with Some s -> Text s | None -> Null);
      (match error with Some s -> Text s | None -> Null) ]
  in
  match check_cells_classified probe with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db job_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ job_table))
      | Some t -> (
          match job_get_classified db notification_id with
          | Error _ as e -> e
          | Ok None -> Ok false
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match job_row_of_cells cells with
                  | Some r
                    when r.jb_notification_id = notification_id ->
                      job_cells
                        { r with jb_status = status;
                          jb_output = output; jb_error = error;
                          jb_updated = now_ms }
                  | _ -> cells)
              |> Result.map (fun () -> true)))

let job_delete_classified db notification_id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db job_table (fun row ->
         match job_row_of_cells row with
         | Some r -> r.jb_notification_id = notification_id
         | None -> false))

let job_delete db notification_id =
  Result.map_error classified_error_to_string
    (job_delete_classified db notification_id)

let job_delete_session_classified db session_id =
  delete_where_classified db job_table (fun row ->
      match job_row_of_cells row with
      | Some r -> r.jb_session_id = session_id
      | None -> false)

let job_delete_session db session_id =
  Result.map_error classified_error_to_string
    (job_delete_session_classified db session_id)

(* ---- account / control_account / event / session_asset
   (phase 14) ----

   account (8 cols, id PK) and control_account (8 cols,
   (email,url) PK) carry access/refresh tokens: wiring them
   follows the phase-14 assignment, but the credential /
   env_secret caveat applies in full -- on the duck path the
   tokens live in the duck file (0600, atomic save) and the
   original binary cannot read them (same-library inter-read
   unmet).  No OCaml SQL caller reads/writes either table yet
   (grep-verified; account_state.active_account_id FKs to
   account but nothing writes account rows), so the store
   modules are the wiring points, like job in phase 13.
   account_state's ON DELETE SET NULL is enforced at the raw
   row layer since phase 24.
   event (6 cols, id PK, FK aggregate_id ->
   event_sequence ON DELETE CASCADE): no SQL caller either
   (durable events go through event_sequence append); the
   cascade is enforced at the raw row layer since phase 24;
   delete_aggregate remains as an explicit entry point.  Unique (aggregate_id, seq) is
   not in the schema, so insert only checks the PK.
   session_asset (21 cols, id PK, FK session_id ->
   session_v2 CASCADE, blob_id -> blob_v2 SET NULL): real
   readers exist (list/all in sqlite_store, now dispatching);
   the asset_rows_sql write scripts still run against sqlite
   (blob subqueries), so duck rows come from the store
   wiring point and sqlite-written rows are invisible on the
   duck read path -- known cross-backend gap, same shape as
   phase 12/13.  remove_session deletes duck asset rows
   explicitly. *)



let account_init db =
  match create_table db account_table account_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db account_table <> None -> Ok ()
  | Error _ as e -> e

type account_row = {
  ac_id : string;
  ac_email : string;
  ac_url : string;
  ac_access_token : string;
  ac_refresh_token : string;
  ac_token_expiry : int64 option;
  ac_created : int64;
  ac_updated : int64;
}

let account_cells r =
  [ Text r.ac_id; Text r.ac_email; Text r.ac_url;
    Text r.ac_access_token; Text r.ac_refresh_token;
    (match r.ac_token_expiry with
     | Some n -> Int n
     | None -> Null);
    Int r.ac_created; Int r.ac_updated ]

let account_row_of_cells = function
  | [ Text id; Text email; Text url; Text access; Text refresh;
      expiry; Int created; Int updated ] ->
      Some
        { ac_id = id; ac_email = email; ac_url = url;
          ac_access_token = access; ac_refresh_token = refresh;
          ac_token_expiry =
            (match expiry with Int n -> Some n | _ -> None);
          ac_created = created; ac_updated = updated }
  | _ -> None

let account_all_classified db =
  Result.map
    (List.filter_map account_row_of_cells)
    (select_all_classified db account_table)

let account_all db =
  match account_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let account_get_classified db id =
  keyed_first_classified db account_table "id" (Text id)
    (fun cells ->
      match account_row_of_cells cells with
      | Some r when r.ac_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.ac_id = id))
        (account_all_classified db))

let account_get db id =
  match account_get_classified db id with
  | Ok v -> v
  | Error _ -> None

let account_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare a.ac_created b.ac_created with
         | 0 -> String.compare a.ac_id b.ac_id
         | n -> n))
    (account_all_classified db)

let account_list db =
  match account_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let account_insert db row =
  match check_cells (account_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if account_get db row.ac_id <> None then
        Error ("UNIQUE constraint failed: account.id: " ^ row.ac_id)
      else insert db account_table (account_cells row)

let account_upsert db row =
  match check_cells (account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db account_table with
      | None -> Error ("no such table: " ^ account_table)
      | Some t -> (
          match account_get db row.ac_id with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match account_row_of_cells cells with
                  | Some r when r.ac_id = row.ac_id ->
                      account_cells
                        { row with ac_created = old.ac_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db account_table (account_cells row)))

(* Phase 97: classified twins for the account /
   control_account domain writes.  Five of the plain
   writes swallow their internal getter: on a corrupt
   (or base-file-deleted) account table insert / upsert
   insert a duplicate id row (200 -> 201, time_created
   reset shape), control_account insert / upsert do the
   same for the (email, url) key, and
   control_account_set_active reports [Ok false] as if
   the target row were absent.  The twins refuse on the
   classified internal reads (kind at the raise site,
   historical message verbatim) and write nothing.  The
   plain forms keep their exact historical behaviour,
   swallowing included -- the twins are the safe shape.
   The two deletes did not swallow; their plain forms
   become string wrappers over the twins below. *)
let account_insert_classified db row =
  match check_cells_classified (account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match account_get_classified db row.ac_id with
      | Error _ as e -> e
      | Ok (Some _) ->
          Error
            (classified Other_error
               ("UNIQUE constraint failed: account.id: " ^ row.ac_id))
      | Ok None -> insert_classified db account_table (account_cells row))

let account_upsert_classified db row =
  match check_cells_classified (account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db account_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ account_table))
      | Some t -> (
          match account_get_classified db row.ac_id with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match account_row_of_cells cells with
                  | Some r when r.ac_id = row.ac_id ->
                      account_cells { row with ac_created = old.ac_created }
                  | _ -> cells)
          | Ok None ->
              insert_classified db account_table (account_cells row)))

let account_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db account_table (fun row ->
         match account_row_of_cells row with
         | Some r -> r.ac_id = id
         | None -> false))

let account_delete db id =
  Result.map_error classified_error_to_string
    (account_delete_classified db id)



let control_account_init db =
  match
    create_table db control_account_table control_account_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db control_account_table <> None ->
      Ok ()
  | Error _ as e -> e

type control_account_row = {
  ca_email : string;
  ca_url : string;
  ca_access_token : string;
  ca_refresh_token : string;
  ca_token_expiry : int64 option;
  ca_active : int64;
  ca_created : int64;
  ca_updated : int64;
}

let control_account_cells r =
  [ Text r.ca_email; Text r.ca_url; Text r.ca_access_token;
    Text r.ca_refresh_token;
    (match r.ca_token_expiry with
     | Some n -> Int n
     | None -> Null);
    Int r.ca_active; Int r.ca_created; Int r.ca_updated ]

let control_account_row_of_cells = function
  | [ Text email; Text url; Text access; Text refresh; expiry;
      Int active; Int created; Int updated ] ->
      Some
        { ca_email = email; ca_url = url;
          ca_access_token = access; ca_refresh_token = refresh;
          ca_token_expiry =
            (match expiry with Int n -> Some n | _ -> None);
          ca_active = active; ca_created = created;
          ca_updated = updated }
  | _ -> None

let control_account_all_classified db =
  Result.map
    (List.filter_map control_account_row_of_cells)
    (select_all_classified db control_account_table)

let control_account_all db =
  match control_account_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let control_account_get_classified db email url =
  keyed_first_classified db control_account_table "email"
    (Text email)
    (fun cells ->
      match control_account_row_of_cells cells with
      | Some r when r.ca_email = email && r.ca_url = url -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r -> r.ca_email = email && r.ca_url = url))
        (control_account_all_classified db))

let control_account_get db email url =
  match control_account_get_classified db email url with
  | Ok v -> v
  | Error _ -> None

let control_account_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match String.compare a.ca_email b.ca_email with
         | 0 -> String.compare a.ca_url b.ca_url
         | n -> n))
    (control_account_all_classified db)

let control_account_list db =
  match control_account_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let control_account_insert db row =
  match check_cells (control_account_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if control_account_get db row.ca_email row.ca_url <> None
      then
        Error
          ("UNIQUE constraint failed: control_account.email, \
            control_account.url: " ^ row.ca_email)
      else
        insert db control_account_table (control_account_cells row)

let control_account_upsert db row =
  match check_cells (control_account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db control_account_table with
      | None -> Error ("no such table: " ^ control_account_table)
      | Some t -> (
          match control_account_get db row.ca_email row.ca_url with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match control_account_row_of_cells cells with
                  | Some r
                    when r.ca_email = row.ca_email
                         && r.ca_url = row.ca_url ->
                      control_account_cells
                        { row with ca_created = old.ca_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db control_account_table
                (control_account_cells row)))

(* Exactly one active row: clear every row, then set the
   target.  Returns whether the target row exists. *)
let control_account_set_active db email url =
  match find_table db control_account_table with
  | None -> Error ("no such table: " ^ control_account_table)
  | Some t ->
      let matched =
        control_account_get db email url <> None
      in
      if not matched then Ok false
      else
        map_rows_journal db t (fun cells ->
            match control_account_row_of_cells cells with
            | Some r ->
                control_account_cells
                  { r with
                    ca_active =
                      (if r.ca_email = email && r.ca_url = url
                       then 1L
                       else 0L) }
            | None -> cells)
        |> Result.map (fun () -> matched)

let control_account_insert_classified db row =
  match check_cells_classified (control_account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match control_account_get_classified db row.ca_email row.ca_url with
      | Error _ as e -> e
      | Ok (Some _) ->
          Error
            (classified Other_error
               ("UNIQUE constraint failed: control_account.email, \
                 control_account.url: " ^ row.ca_email))
      | Ok None ->
          insert_classified db control_account_table
            (control_account_cells row))

let control_account_upsert_classified db row =
  match check_cells_classified (control_account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db control_account_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ control_account_table))
      | Some t -> (
          match
            control_account_get_classified db row.ca_email row.ca_url
          with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match control_account_row_of_cells cells with
                  | Some r
                    when r.ca_email = row.ca_email
                         && r.ca_url = row.ca_url ->
                      control_account_cells
                        { row with ca_created = old.ca_created }
                  | _ -> cells)
          | Ok None ->
              insert_classified db control_account_table
                (control_account_cells row)))

let control_account_set_active_classified db email url =
  match find_table db control_account_table with
  | None ->
      Error
        (classified Other_error ("no such table: " ^ control_account_table))
  | Some t -> (
      match control_account_get_classified db email url with
      | Error _ as e -> e
      | Ok None -> Ok false
      | Ok (Some _) ->
          Result.map (fun () -> true)
            (map_rows_journal_classified db t (fun cells ->
                 match control_account_row_of_cells cells with
                 | Some r ->
                     control_account_cells
                       { r with
                         ca_active =
                           (if r.ca_email = email && r.ca_url = url
                            then 1L
                            else 0L) }
                 | None -> cells)))

let control_account_delete_classified db email url =
  Result.map (fun n -> n > 0)
    (delete_where_classified db control_account_table (fun row ->
         match control_account_row_of_cells row with
         | Some r -> r.ca_email = email && r.ca_url = url
         | None -> false))

let control_account_delete db email url =
  Result.map_error classified_error_to_string
    (control_account_delete_classified db email url)



let event_init db =
  match create_table db event_table event_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db event_table <> None -> Ok ()
  | Error _ as e -> e

type event_row = {
  ev_id : string;
  ev_aggregate_id : string;
  ev_seq : int64;
  ev_created : int64;
  ev_type : string;
  ev_data : string;
}

let event_cells r =
  [ Text r.ev_id; Text r.ev_aggregate_id; Int r.ev_seq;
    Int r.ev_created; Text r.ev_type; Text r.ev_data ]

let event_row_of_cells = function
  | [ Text id; Text aggregate; Int seq; Int created; Text type_;
      Text data ] ->
      Some
        { ev_id = id; ev_aggregate_id = aggregate; ev_seq = seq;
          ev_created = created; ev_type = type_; ev_data = data }
  | _ -> None

let event_all_classified db =
  Result.map (List.filter_map event_row_of_cells)
    (select_all_classified db event_table)

let event_all db =
  match event_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let event_get_classified db id =
  keyed_first_classified db event_table "id" (Text id)
    (fun cells ->
      match event_row_of_cells cells with
      | Some r when r.ev_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.ev_id = id))
        (event_all_classified db))

let event_get db id =
  match event_get_classified db id with
  | Ok v -> v
  | Error _ -> None

let event_list_aggregate_classified db aggregate_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.ev_aggregate_id = aggregate_id)
      |> List.sort (fun a b ->
             match Int64.compare a.ev_seq b.ev_seq with
             | 0 -> String.compare a.ev_id b.ev_id
             | n -> n))
    (keyed_list_classified db event_table "aggregate_id"
       (Text aggregate_id) event_row_of_cells
       (fun () -> event_all_classified db))

let event_list_aggregate db aggregate_id =
  match event_list_aggregate_classified db aggregate_id with
  | Ok rows -> rows
  | Error _ -> []

let event_insert db row =
  match check_cells (event_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if event_get db row.ev_id <> None then
        Error ("UNIQUE constraint failed: event.id: " ^ row.ev_id)
      else insert db event_table (event_cells row)

(* Phase 103: classified twins for the event /
   session_asset writes.  Two plain writes swallow the
   internal read failure and act on it: [event_insert]
   probes through the swallowing [event_get], so a corrupt
   segment reads as "no such id" and an existing id is
   blind-inserted as a duplicate (the aggregate FK parent
   read still stops the deleted-base shape, as a bare io
   string); [session_asset_put] probes through the
   swallowing [session_asset_get] and blind-inserts a
   duplicate id instead of replacing, same shape.  The
   other seven answer corrupt / io / no-table refusals as
   indistinguishable bare strings.  The twins probe
   through the classified getters and refuse on a failed
   read, writing nothing; kind at the raise site,
   historical message verbatim.  Plain forms keep their
   exact historical behaviour, swallowing included; the
   non-swallowing ones become the twins' string
   wrappers. *)

let event_insert_classified db row =
  match check_cells_classified (event_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match event_get_classified db row.ev_id with
      | Error _ as e -> e
      | Ok (Some _) ->
          Error
            (classified Other_error
               ("UNIQUE constraint failed: event.id: " ^ row.ev_id))
      | Ok None -> insert_classified db event_table (event_cells row))

let event_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db event_table (fun row ->
         match event_row_of_cells row with
         | Some r -> r.ev_id = id
         | None -> false))

let event_delete db id =
  Result.map_error classified_error_to_string
    (event_delete_classified db id)

let event_delete_aggregate_classified db aggregate_id =
  delete_where_classified db event_table (fun row ->
      match event_row_of_cells row with
      | Some r -> r.ev_aggregate_id = aggregate_id
      | None -> false)

let event_delete_aggregate db aggregate_id =
  Result.map_error classified_error_to_string
    (event_delete_aggregate_classified db aggregate_id)

(* v1_migration duck path (phase 20): clear every event row,
   mirroring the sqlite batched DELETE FROM event. *)
let event_delete_all_classified db =
  delete_where_classified db event_table (fun _ -> true)

let event_delete_all db =
  Result.map_error classified_error_to_string
    (event_delete_all_classified db)



let session_asset_init db =
  match create_table db session_asset_table session_asset_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db session_asset_table <> None -> Ok ()
  | Error _ as e -> e

type session_asset_row = {
  sa_id : string;
  sa_session_id : string;
  sa_message_id : string;
  sa_seq : int64;
  sa_position : int64;
  sa_call_id : string option;
  sa_source : string;
  sa_type : string;
  sa_mime : string;
  sa_name : string option;
  sa_key : string;
  sa_blob_id : string option;
  sa_path : string option;
  sa_environment_id : string option;
  sa_bytes : int64 option;
  sa_width : int64 option;
  sa_height : int64 option;
  sa_duration_ms : int64 option;
  sa_text : string option;
  sa_created : int64;
  sa_updated : int64;
}

let session_asset_cells r =
  let opt = function Some s -> Text s | None -> Null in
  let opti = function Some n -> Int n | None -> Null in
  [ Text r.sa_id; Text r.sa_session_id; Text r.sa_message_id;
    Int r.sa_seq; Int r.sa_position; opt r.sa_call_id;
    Text r.sa_source; Text r.sa_type; Text r.sa_mime;
    opt r.sa_name; Text r.sa_key; opt r.sa_blob_id;
    opt r.sa_path; opt r.sa_environment_id; opti r.sa_bytes;
    opti r.sa_width; opti r.sa_height; opti r.sa_duration_ms;
    opt r.sa_text; Int r.sa_created; Int r.sa_updated ]

let session_asset_row_of_cells = function
  | [ Text id; Text session_id; Text message_id; Int seq;
      Int position; call_id; Text source; Text type_; Text mime;
      name; Text key; blob_id; path; environment_id; bytes;
      width; height; duration_ms; text; Int created;
      Int updated ] ->
      let opt = function Text s -> Some s | _ -> None in
      let opti = function Int n -> Some n | _ -> None in
      Some
        { sa_id = id; sa_session_id = session_id;
          sa_message_id = message_id; sa_seq = seq;
          sa_position = position; sa_call_id = opt call_id;
          sa_source = source; sa_type = type_; sa_mime = mime;
          sa_name = opt name; sa_key = key;
          sa_blob_id = opt blob_id; sa_path = opt path;
          sa_environment_id = opt environment_id;
          sa_bytes = opti bytes; sa_width = opti width;
          sa_height = opti height;
          sa_duration_ms = opti duration_ms; sa_text = opt text;
          sa_created = created; sa_updated = updated }
  | _ -> None

let session_asset_all_classified db =
  Result.map
    (List.filter_map session_asset_row_of_cells)
    (select_all_classified db session_asset_table)

let session_asset_all db =
  match session_asset_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let session_asset_get_classified db id =
  keyed_first_classified db session_asset_table "id" (Text id)
    (fun cells ->
      match session_asset_row_of_cells cells with
      | Some r when r.sa_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.sa_id = id))
        (session_asset_all_classified db))

let session_asset_get db id =
  match session_asset_get_classified db id with
  | Ok v -> v
  | Error _ -> None

let session_asset_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.sa_session_id = session_id)
      |> List.sort (fun a b ->
             match Int64.compare a.sa_seq b.sa_seq with
             | 0 -> (
                 match Int64.compare a.sa_position b.sa_position with
                 | 0 -> String.compare a.sa_id b.sa_id
                 | n -> n)
             | n -> n))
    (keyed_list_classified db session_asset_table "session_id"
       (Text session_id) session_asset_row_of_cells (fun () ->
         scan_list_by_classified db session_asset_table "session_id"
           session_id session_asset_row_of_cells))

let session_asset_list_session db session_id =
  match session_asset_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

(* INSERT OR REPLACE by id, like the asset_rows_sql scripts. *)
let session_asset_put db row =
  match check_cells (session_asset_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_asset_table with
      | None -> Error ("no such table: " ^ session_asset_table)
      | Some t -> (
          match session_asset_get db row.sa_id with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match session_asset_row_of_cells cells with
                  | Some r when r.sa_id = row.sa_id ->
                      session_asset_cells row
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db session_asset_table
                (session_asset_cells row)))

(* Phase 103 twins (see the event note above). *)
let session_asset_put_classified db row =
  match check_cells_classified (session_asset_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_asset_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ session_asset_table))
      | Some t -> (
          match session_asset_get_classified db row.sa_id with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match session_asset_row_of_cells cells with
                  | Some r when r.sa_id = row.sa_id ->
                      session_asset_cells row
                  | _ -> cells)
          | Ok None ->
              insert_classified db session_asset_table
                (session_asset_cells row)))

let session_asset_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db session_asset_table (fun row ->
         match session_asset_row_of_cells row with
         | Some r -> r.sa_id = id
         | None -> false))

let session_asset_delete db id =
  Result.map_error classified_error_to_string
    (session_asset_delete_classified db id)

let session_asset_delete_session_classified db session_id =
  delete_where_classified db session_asset_table (fun row ->
      match session_asset_row_of_cells row with
      | Some r -> r.sa_session_id = session_id
      | None -> false)

let session_asset_delete_session db session_id =
  Result.map_error classified_error_to_string
    (session_asset_delete_session_classified db session_id)

let session_asset_delete_message_classified db message_id =
  delete_where_classified db session_asset_table (fun row ->
      match session_asset_row_of_cells row with
      | Some r -> r.sa_message_id = message_id
      | None -> false)

let session_asset_delete_message db message_id =
  Result.map_error classified_error_to_string
    (session_asset_delete_message_classified db message_id)

(* FK ON DELETE SET NULL compensation (phase 20): deleting a
   blob_v2 row nulls session_asset.blob_id instead of leaving
   it dangling.  Returns rows changed. *)
let session_asset_clear_blob_classified db blob_id =
  match find_table db session_asset_table with
  | None ->
      Error
        (classified Other_error ("no such table: " ^ session_asset_table))
  | Some t ->
      let changed = ref 0 in
      map_rows_journal_classified db t (fun cells ->
          match session_asset_row_of_cells cells with
          | Some r when r.sa_blob_id = Some blob_id ->
              incr changed;
              session_asset_cells { r with sa_blob_id = None }
          | _ -> cells)
      |> Result.map (fun () -> !changed)

let session_asset_clear_blob db blob_id =
  Result.map_error classified_error_to_string
    (session_asset_clear_blob_classified db blob_id)



(* ---- artifact ---- *)



let artifact_init db = p15_init db artifact_table artifact_columns

type artifact_row = {
  art_id : string;
  art_project_id : string;
  art_session_id : string option;
  art_directory : string;
  art_provider : string;
  art_title : string;
  art_entry : string;
  art_url : string;
  art_visibility : string option;
  art_destination : string option;
  art_manifest : string option;
  art_receipt : string option;
  art_created : int64;
  art_updated : int64;
}

let artifact_cells r =
  [ Text r.art_id; Text r.art_project_id; p15_opt r.art_session_id;
    Text r.art_directory; Text r.art_provider; Text r.art_title;
    Text r.art_entry; Text r.art_url; p15_opt r.art_visibility;
    p15_opt r.art_destination; p15_opt r.art_manifest;
    p15_opt r.art_receipt; Int r.art_created; Int r.art_updated ]

let artifact_row_of_cells = function
  | [ Text id; Text project_id; session_id; Text directory;
      Text provider; Text title; Text entry; Text url; visibility;
      destination; manifest; receipt; Int created; Int updated ] ->
      Some
        { art_id = id; art_project_id = project_id;
          art_session_id = p15_unopt session_id;
          art_directory = directory; art_provider = provider;
          art_title = title; art_entry = entry; art_url = url;
          art_visibility = p15_unopt visibility;
          art_destination = p15_unopt destination;
          art_manifest = p15_unopt manifest;
          art_receipt = p15_unopt receipt; art_created = created;
          art_updated = updated }
  | _ -> None

(* Phase 92: classified twins for the artifact /
   automation / blob-family getters below (kind at the
   raise site on the phase-88/89 cores; the option/list/
   bool forms keep their exact historical behaviour,
   swallowing included). *)
let artifact_all_classified db =
  p15_all_classified db artifact_table artifact_row_of_cells

let artifact_all db =
  match artifact_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let artifact_get_classified db id =
  keyed_first_classified db artifact_table "id" (Text id)
    (fun cells ->
      match artifact_row_of_cells cells with
      | Some r when r.art_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.art_id = id))
        (artifact_all_classified db))

let artifact_get db id =
  match artifact_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* server_gap load order: time_updated DESC, id ASC *)
let artifact_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare b.art_updated a.art_updated with
         | 0 -> String.compare a.art_id b.art_id
         | n -> n))
    (artifact_all_classified db)

let artifact_list db =
  match artifact_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Phase 105: classified twins for the remaining p15
   domain writes (artifact / automation / blob / blob_ref /
   blob_v2 / blob_ref_v2 here, credential / env_secret
   below) on the phase-94/104 classified cores.  Kind at
   the raise site, historical message verbatim; the plain
   forms are string wrappers, except [blob_v2_update],
   whose plain form swallows its getter (corrupt / io /
   no-table all read as "no such row", [Ok false]) and
   keeps that exact shape -- its twin reads classified,
   refuses, and writes nothing. *)
let artifact_put_classified db row =
  p15_put_classified db artifact_table (artifact_cells row) (function
    | Text id :: _ -> id = row.art_id
    | _ -> false)

let artifact_put db row =
  Result.map_error classified_error_to_string
    (artifact_put_classified db row)

let artifact_delete_classified db id =
  p15_delete_classified db artifact_table (function
    | Text k :: _ -> k = id
    | _ -> false)

let artifact_delete db id =
  Result.map_error classified_error_to_string
    (artifact_delete_classified db id)

(* ---- automation ---- *)



let automation_init db =
  p15_init db automation_table automation_columns

type automation_row = {
  aut_id : string;
  aut_project_id : string;
  aut_session_id : string option;
  aut_directory : string;
  aut_name : string;
  aut_trigger : string option;
  aut_tz : string;
  aut_action : string option;
  aut_status : string;
  aut_next_due_at : int64 option;
  aut_expires_at : int64 option;
  aut_run_count : int64;
  aut_failures : int64;
  aut_last_run_at : int64 option;
  aut_last_message_id : string option;
  aut_last_outcome : string option;
  aut_last_output : string option;
  aut_timeout : string option;
  aut_retry_at : int64 option;
  aut_state : string option;
  aut_event_position : string option;
  aut_created : int64;
  aut_updated : int64;
}

let automation_cells r =
  [ Text r.aut_id; Text r.aut_project_id; p15_opt r.aut_session_id;
    Text r.aut_directory; Text r.aut_name; p15_opt r.aut_trigger;
    Text r.aut_tz; p15_opt r.aut_action; Text r.aut_status;
    p15_opti r.aut_next_due_at; p15_opti r.aut_expires_at;
    Int r.aut_run_count; Int r.aut_failures;
    p15_opti r.aut_last_run_at; p15_opt r.aut_last_message_id;
    p15_opt r.aut_last_outcome; p15_opt r.aut_last_output;
    p15_opt r.aut_timeout; p15_opti r.aut_retry_at;
    p15_opt r.aut_state; p15_opt r.aut_event_position;
    Int r.aut_created; Int r.aut_updated ]

let automation_row_of_cells = function
  | [ Text id; Text project_id; session_id; Text directory;
      Text name; trigger; Text tz; action; Text status; next_due_at;
      expires_at; Int run_count; Int failures; last_run_at;
      last_message_id; last_outcome; last_output; timeout; retry_at;
      state; event_position; Int created; Int updated ] ->
      Some
        { aut_id = id; aut_project_id = project_id;
          aut_session_id = p15_unopt session_id;
          aut_directory = directory; aut_name = name;
          aut_trigger = p15_unopt trigger; aut_tz = tz;
          aut_action = p15_unopt action; aut_status = status;
          aut_next_due_at = p15_unopti next_due_at;
          aut_expires_at = p15_unopti expires_at;
          aut_run_count = run_count; aut_failures = failures;
          aut_last_run_at = p15_unopti last_run_at;
          aut_last_message_id = p15_unopt last_message_id;
          aut_last_outcome = p15_unopt last_outcome;
          aut_last_output = p15_unopt last_output;
          aut_timeout = p15_unopt timeout;
          aut_retry_at = p15_unopti retry_at;
          aut_state = p15_unopt state;
          aut_event_position = p15_unopt event_position;
          aut_created = created; aut_updated = updated }
  | _ -> None

let automation_all_classified db =
  p15_all_classified db automation_table automation_row_of_cells

let automation_all db =
  match automation_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let automation_get_classified db id =
  keyed_first_classified db automation_table "id" (Text id)
    (fun cells ->
      match automation_row_of_cells cells with
      | Some r when r.aut_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.aut_id = id))
        (automation_all_classified db))

let automation_get db id =
  match automation_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* server_gap load order: time_created ASC, id ASC *)
let automation_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare a.aut_created b.aut_created with
         | 0 -> String.compare a.aut_id b.aut_id
         | n -> n))
    (automation_all_classified db)

let automation_list db =
  match automation_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let automation_put_classified db row =
  p15_put_classified db automation_table (automation_cells row) (function
    | Text id :: _ -> id = row.aut_id
    | _ -> false)

let automation_put db row =
  Result.map_error classified_error_to_string
    (automation_put_classified db row)

let automation_delete_classified db id =
  p15_delete_classified db automation_table (function
    | Text k :: _ -> k = id
    | _ -> false)

let automation_delete db id =
  Result.map_error classified_error_to_string
    (automation_delete_classified db id)

(* ---- blob (legacy, data inline) ---- *)



let blob_init db = p15_init db blob_table blob_columns

type blob_row = {
  blo_hash : string;
  blo_mime : string;
  blo_bytes : int64;
  blo_width : int64 option;
  blo_height : int64 option;
  blo_data : string;
  blo_created : int64;
}

let blob_cells r =
  [ Text r.blo_hash; Text r.blo_mime; Int r.blo_bytes;
    p15_opti r.blo_width; p15_opti r.blo_height; Text r.blo_data;
    Int r.blo_created ]

let blob_row_of_cells = function
  | [ Text hash; Text mime; Int bytes; width; height; Text data;
      Int created ] ->
      Some
        { blo_hash = hash; blo_mime = mime; blo_bytes = bytes;
          blo_width = p15_unopti width;
          blo_height = p15_unopti height; blo_data = data;
          blo_created = created }
  | _ -> None

let blob_all_classified db =
  p15_all_classified db blob_table blob_row_of_cells

let blob_all db =
  match blob_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_get_classified db hash =
  keyed_first_classified db blob_table "hash" (Text hash)
    (fun cells ->
      match blob_row_of_cells cells with
      | Some r when r.blo_hash = hash -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.blo_hash = hash))
        (blob_all_classified db))

let blob_get db hash =
  match blob_get_classified db hash with
  | Ok v -> v
  | Error _ -> None

let blob_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare a.blo_created b.blo_created with
         | 0 -> String.compare a.blo_hash b.blo_hash
         | n -> n))
    (blob_all_classified db)

let blob_list db =
  match blob_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* data over the 1MiB cell bound errors and keeps the old row *)
let blob_put_classified db row =
  p15_put_classified db blob_table (blob_cells row) (function
    | Text hash :: _ -> hash = row.blo_hash
    | _ -> false)

let blob_put db row =
  Result.map_error classified_error_to_string
    (blob_put_classified db row)

let blob_delete_classified db hash =
  p15_delete_classified db blob_table (function
    | Text k :: _ -> k = hash
    | _ -> false)

let blob_delete db hash =
  Result.map_error classified_error_to_string
    (blob_delete_classified db hash)

(* ---- blob_ref (legacy) ---- *)



let blob_ref_init db = p15_init db blob_ref_table blob_ref_columns

type blob_ref_row = {
  bref_session_id : string;
  bref_message_id : string;
  bref_hash : string;
  bref_seq : int64;
}

let blob_ref_cells r =
  [ Text r.bref_session_id; Text r.bref_message_id;
    Text r.bref_hash; Int r.bref_seq ]

let blob_ref_row_of_cells = function
  | [ Text session_id; Text message_id; Text hash; Int seq ] ->
      Some
        { bref_session_id = session_id; bref_message_id = message_id;
          bref_hash = hash; bref_seq = seq }
  | _ -> None

let blob_ref_all_classified db =
  p15_all_classified db blob_ref_table blob_ref_row_of_cells

let blob_ref_all db =
  match blob_ref_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_ref_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.bref_session_id = session_id)
      |> List.sort (fun a b ->
             match Int64.compare a.bref_seq b.bref_seq with
             | 0 -> (
                 match
                   String.compare a.bref_message_id b.bref_message_id
                 with
                 | 0 -> String.compare a.bref_hash b.bref_hash
                 | n -> n)
             | n -> n))
    (keyed_list_classified db blob_ref_table "session_id"
       (Text session_id) blob_ref_row_of_cells (fun () ->
         blob_ref_all_classified db))

let blob_ref_list_session db session_id =
  match blob_ref_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

let blob_ref_put_classified db row =
  p15_put_classified db blob_ref_table (blob_ref_cells row) (function
    | [ Text s; Text m; Text h; _ ] ->
        s = row.bref_session_id && m = row.bref_message_id
        && h = row.bref_hash
    | _ -> false)

let blob_ref_put db row =
  Result.map_error classified_error_to_string
    (blob_ref_put_classified db row)

let blob_ref_delete_classified db session_id message_id hash =
  p15_delete_classified db blob_ref_table (function
    | [ Text s; Text m; Text h; _ ] ->
        s = session_id && m = message_id && h = hash
    | _ -> false)

let blob_ref_delete db session_id message_id hash =
  Result.map_error classified_error_to_string
    (blob_ref_delete_classified db session_id message_id hash)

let blob_ref_delete_session_classified db session_id =
  delete_where_classified db blob_ref_table (function
    | Text s :: _ -> s = session_id
    | _ -> false)

let blob_ref_delete_session db session_id =
  Result.map_error classified_error_to_string
    (blob_ref_delete_session_classified db session_id)

let blob_ref_delete_hash_classified db hash =
  delete_where_classified db blob_ref_table (function
    | [ _; _; Text h; _ ] -> h = hash
    | _ -> false)

let blob_ref_delete_hash db hash =
  Result.map_error classified_error_to_string
    (blob_ref_delete_hash_classified db hash)

(* ---- blob_v2 (catalog; bytes stay files) ---- *)



let blob_v2_init db = p15_init db blob_v2_table blob_v2_columns

type blob_v2_row = {
  bv2_id : string;
  bv2_session_id : string option;
  bv2_hash : string;
  bv2_mime : string;
  bv2_bytes : int64;
  bv2_name : string option;
  bv2_width : int64 option;
  bv2_height : int64 option;
  bv2_duration_ms : int64 option;
  bv2_metadata : string option;
  bv2_created : int64;
  bv2_updated : int64;
}

let blob_v2_cells r =
  [ Text r.bv2_id; p15_opt r.bv2_session_id; Text r.bv2_hash;
    Text r.bv2_mime; Int r.bv2_bytes; p15_opt r.bv2_name;
    p15_opti r.bv2_width; p15_opti r.bv2_height;
    p15_opti r.bv2_duration_ms; p15_opt r.bv2_metadata;
    Int r.bv2_created; Int r.bv2_updated ]

let blob_v2_row_of_cells = function
  | [ Text id; session_id; Text hash; Text mime; Int bytes; name;
      width; height; duration_ms; metadata; Int created;
      Int updated ] ->
      Some
        { bv2_id = id; bv2_session_id = p15_unopt session_id;
          bv2_hash = hash; bv2_mime = mime; bv2_bytes = bytes;
          bv2_name = p15_unopt name; bv2_width = p15_unopti width;
          bv2_height = p15_unopti height;
          bv2_duration_ms = p15_unopti duration_ms;
          bv2_metadata = p15_unopt metadata; bv2_created = created;
          bv2_updated = updated }
  | _ -> None

let blob_v2_all_classified db =
  p15_all_classified db blob_v2_table blob_v2_row_of_cells

let blob_v2_all db =
  match blob_v2_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_v2_get_classified db id =
  keyed_first_classified db blob_v2_table "id" (Text id)
    (fun cells ->
      match blob_v2_row_of_cells cells with
      | Some r when r.bv2_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.bv2_id = id))
        (blob_v2_all_classified db))

let blob_v2_get db id =
  match blob_v2_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* blob_store list order: time_created DESC, id ASC *)
let blob_v2_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare b.bv2_created a.bv2_created with
         | 0 -> String.compare a.bv2_id b.bv2_id
         | n -> n))
    (blob_v2_all_classified db)

let blob_v2_list db =
  match blob_v2_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_v2_insert_classified db row =
  p15_insert_classified db blob_v2_table (blob_v2_cells row)
    (function Text id :: _ -> id = row.bv2_id | _ -> false)
    ("blob_v2.id: " ^ row.bv2_id)

let blob_v2_insert db row =
  Result.map_error classified_error_to_string
    (blob_v2_insert_classified db row)

let blob_v2_put_classified db row =
  p15_put_classified db blob_v2_table (blob_v2_cells row) (function
    | Text id :: _ -> id = row.bv2_id
    | _ -> false)

let blob_v2_put db row =
  Result.map_error classified_error_to_string
    (blob_v2_put_classified db row)

(* blob_store update: name/metadata when given, time_updated
   always; returns whether the row exists.  Phase 105: the
   classified twin reads through the classified getter and
   refuses (writing nothing) where the plain form below
   swallows the getter error as "no such row" ([Ok false]
   on corrupt / io / no-table alike, historical shape
   pinned by test). *)
let blob_v2_update_classified db id ~name ~metadata ~updated =
  match blob_v2_get_classified db id with
  | Error _ as e -> e
  | Ok None -> Ok false
  | Ok (Some old) ->
      let row =
        { old with
          bv2_name =
            (match name with Some _ -> name | None -> old.bv2_name);
          bv2_metadata =
            (match metadata with
             | Some _ -> metadata
             | None -> old.bv2_metadata);
          bv2_updated = updated }
      in
      Result.map (fun () -> true) (blob_v2_put_classified db row)

let blob_v2_update db id ~name ~metadata ~updated =
  match blob_v2_get db id with
  | None -> Ok false
  | Some old ->
      let row =
        { old with
          bv2_name =
            (match name with Some _ -> name | None -> old.bv2_name);
          bv2_metadata =
            (match metadata with
             | Some _ -> metadata
             | None -> old.bv2_metadata);
          bv2_updated = updated }
      in
      Result.map (fun () -> true) (blob_v2_put db row)

let blob_v2_delete_classified db id =
  p15_delete_classified db blob_v2_table (function
    | Text k :: _ -> k = id
    | _ -> false)

let blob_v2_delete db id =
  Result.map_error classified_error_to_string
    (blob_v2_delete_classified db id)

(* Covering-meta path does not read row bytes, so row
   corruption stays invisible there (phase-88
   session_v2_exists visibility, unchanged). *)
let blob_v2_hash_exists_classified db hash =
  match
    keyed_meta_classified_opt db blob_v2_table "hash" (Text hash)
  with
  | Some result ->
      Result.map
        (List.exists (fun m ->
             (* shape-checked, as the parsed scan defines it *)
             match m.meta_cells with
             | [ Meta_text_len _; _; Meta_text_len _;
                 Meta_text_len _; Meta_int _; _; _; _; _; _;
                 Meta_int _; Meta_int _ ] ->
                 true
             | _ -> false))
        result
  | None ->
      Result.map
        (List.exists (fun r -> r.bv2_hash = hash))
        (blob_v2_all_classified db)

let blob_v2_hash_exists db hash =
  match blob_v2_hash_exists_classified db hash with
  | Ok v -> v
  | Error _ -> false

(* ---- blob_ref_v2 ---- *)



let blob_ref_v2_init db =
  p15_init db blob_ref_v2_table blob_ref_v2_columns

type blob_ref_v2_row = {
  br2_session_id : string;
  br2_message_id : string;
  br2_blob_id : string;
  br2_seq : int64;
}

let blob_ref_v2_cells r =
  [ Text r.br2_session_id; Text r.br2_message_id;
    Text r.br2_blob_id; Int r.br2_seq ]

let blob_ref_v2_row_of_cells = function
  | [ Text session_id; Text message_id; Text blob_id; Int seq ] ->
      Some
        { br2_session_id = session_id; br2_message_id = message_id;
          br2_blob_id = blob_id; br2_seq = seq }
  | _ -> None

let blob_ref_v2_all_classified db =
  p15_all_classified db blob_ref_v2_table blob_ref_v2_row_of_cells

let blob_ref_v2_all db =
  match blob_ref_v2_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_ref_v2_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.br2_session_id = session_id)
      |> List.sort (fun a b ->
             match Int64.compare a.br2_seq b.br2_seq with
             | 0 -> (
                 match
                   String.compare a.br2_message_id b.br2_message_id
                 with
                 | 0 -> String.compare a.br2_blob_id b.br2_blob_id
                 | n -> n)
             | n -> n))
    (keyed_list_classified db blob_ref_v2_table "session_id"
       (Text session_id) blob_ref_v2_row_of_cells (fun () ->
         scan_list_by_classified db blob_ref_v2_table "session_id"
           session_id blob_ref_v2_row_of_cells))

let blob_ref_v2_list_session db session_id =
  match blob_ref_v2_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

(* Covering-meta visibility as [blob_v2_hash_exists]. *)
let blob_ref_v2_exists_blob_classified db blob_id =
  match
    keyed_meta_classified_opt db blob_ref_v2_table "blob_id"
      (Text blob_id)
  with
  | Some result ->
      Result.map
        (List.exists (fun m ->
             match m.meta_cells with
             | [ Meta_text_len _; Meta_text_len _; Meta_text_len _;
                 Meta_int _ ] ->
                 true
             | _ -> false))
        result
  | None ->
      Result.map
        (List.exists (fun r -> r.br2_blob_id = blob_id))
        (blob_ref_v2_all_classified db)

let blob_ref_v2_exists_blob db blob_id =
  match blob_ref_v2_exists_blob_classified db blob_id with
  | Ok v -> v
  | Error _ -> false

let blob_ref_v2_put_classified db row =
  p15_put_classified db blob_ref_v2_table (blob_ref_v2_cells row) (function
    | [ Text s; Text m; Text b; _ ] ->
        s = row.br2_session_id && m = row.br2_message_id
        && b = row.br2_blob_id
    | _ -> false)

let blob_ref_v2_put db row =
  Result.map_error classified_error_to_string
    (blob_ref_v2_put_classified db row)

let blob_ref_v2_delete_classified db session_id message_id blob_id =
  p15_delete_classified db blob_ref_v2_table (function
    | [ Text s; Text m; Text b; _ ] ->
        s = session_id && m = message_id && b = blob_id
    | _ -> false)

let blob_ref_v2_delete db session_id message_id blob_id =
  Result.map_error classified_error_to_string
    (blob_ref_v2_delete_classified db session_id message_id blob_id)

let blob_ref_v2_delete_session_classified db session_id =
  delete_where_classified db blob_ref_v2_table (function
    | Text s :: _ -> s = session_id
    | _ -> false)

let blob_ref_v2_delete_session db session_id =
  Result.map_error classified_error_to_string
    (blob_ref_v2_delete_session_classified db session_id)

let blob_ref_v2_delete_blob_classified db blob_id =
  delete_where_classified db blob_ref_v2_table (function
    | [ _; _; Text b; _ ] -> b = blob_id
    | _ -> false)

let blob_ref_v2_delete_blob db blob_id =
  Result.map_error classified_error_to_string
    (blob_ref_v2_delete_blob_classified db blob_id)


(* ---- codemode_repl family (phase 16) ---- *)

let codemode_repl_blob_init db =
  p15_init db codemode_repl_blob_table codemode_repl_blob_columns

type codemode_repl_blob_row = {
  crb_hash : string; crb_bytes : int64; crb_data : string;
}

let codemode_repl_blob_cells r =
  [ Text r.crb_hash; Int r.crb_bytes; Text r.crb_data ]

let codemode_repl_blob_row_of_cells = function
  | [ Text hash; Int bytes; Text data ] ->
      Some { crb_hash = hash; crb_bytes = bytes; crb_data = data }
  | _ -> None

(* Phase 93: classified twins for the codemode_repl
   getters below (kind at the raise site on the
   phase-88/89 cores; the option/list forms keep their
   exact historical behaviour, swallowing included).
   This closes the domain-getter classified series:
   every *_all/_get/_list domain getter now has a twin. *)
let codemode_repl_blob_all_classified db =
  p15_all_classified db codemode_repl_blob_table
    codemode_repl_blob_row_of_cells

let codemode_repl_blob_all db =
  match codemode_repl_blob_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let codemode_repl_blob_get_classified db hash =
  keyed_first_classified db codemode_repl_blob_table "hash"
    (Text hash)
    (fun cells ->
      match codemode_repl_blob_row_of_cells cells with
      | Some r when r.crb_hash = hash -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.crb_hash = hash))
        (codemode_repl_blob_all_classified db))

let codemode_repl_blob_get db hash =
  match codemode_repl_blob_get_classified db hash with
  | Ok v -> v
  | Error _ -> None

let codemode_repl_blob_list_classified db =
  Result.map
    (List.sort (fun a b -> String.compare a.crb_hash b.crb_hash))
    (codemode_repl_blob_all_classified db)

let codemode_repl_blob_list db =
  match codemode_repl_blob_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Phase 94: classified twins for the codemode_repl
   writes below.  The plain forms keep their exact
   historical behaviour, internal-getter swallowing
   included: on a corrupt ref table the plain
   [codemode_repl_blob_delete_unreferenced] still reads
   "no references" and deletes every blob, the plain
   copy still copies nothing and reports [Ok], and the
   plain ref put still inserts a duplicate.  The
   classified twins instead refuse on the classified
   internal read (kind at the raise site, historical
   message verbatim) and write nothing.  Callers that
   need the safe shape migrate to the twins; the plain
   forms are not silently redefined. *)

(* data over the cell bound errors and keeps the old row *)
let codemode_repl_blob_put_classified db row =
  p15_put_classified db codemode_repl_blob_table
    (codemode_repl_blob_cells row)
    (function Text hash :: _ -> hash = row.crb_hash | _ -> false)

let codemode_repl_blob_put db row =
  Result.map_error classified_error_to_string
    (codemode_repl_blob_put_classified db row)

let codemode_repl_blob_delete_classified db hash =
  p15_delete_classified db codemode_repl_blob_table (function
    | Text k :: _ -> k = hash
    | _ -> false)

let codemode_repl_blob_delete db hash =
  Result.map_error classified_error_to_string
    (codemode_repl_blob_delete_classified db hash)

let codemode_repl_blob_ref_init db =
  p15_init db codemode_repl_blob_ref_table
    codemode_repl_blob_ref_columns

type codemode_repl_blob_ref_row = {
  crr_session_id : string; crr_hash : string;
}

let codemode_repl_blob_ref_cells r =
  [ Text r.crr_session_id; Text r.crr_hash ]

let codemode_repl_blob_ref_row_of_cells = function
  | [ Text session_id; Text hash ] ->
      Some { crr_session_id = session_id; crr_hash = hash }
  | _ -> None

let codemode_repl_blob_ref_all_classified db =
  p15_all_classified db codemode_repl_blob_ref_table
    codemode_repl_blob_ref_row_of_cells

let codemode_repl_blob_ref_all db =
  match codemode_repl_blob_ref_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let codemode_repl_blob_ref_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.crr_session_id = session_id)
      |> List.sort (fun a b -> String.compare a.crr_hash b.crr_hash))
    (keyed_list_classified db codemode_repl_blob_ref_table
       "session_id" (Text session_id)
       codemode_repl_blob_ref_row_of_cells (fun () ->
         codemode_repl_blob_ref_all_classified db))

let codemode_repl_blob_ref_list_session db session_id =
  match
    codemode_repl_blob_ref_list_session_classified db session_id
  with
  | Ok rows -> rows
  | Error _ -> []

(* INSERT OR IGNORE by (session_id, hash).  The classified
   twin refuses when the existence read fails instead of
   inserting blind (the plain form below still does). *)
let codemode_repl_blob_ref_put_classified db row =
  Result.bind (codemode_repl_blob_ref_all_classified db)
    (fun rows ->
      if
        List.exists
          (fun r ->
            r.crr_session_id = row.crr_session_id
            && r.crr_hash = row.crr_hash)
          rows
      then Ok ()
      else
        insert_classified db codemode_repl_blob_ref_table
          (codemode_repl_blob_ref_cells row))

let codemode_repl_blob_ref_put db row =
  if
    List.exists
      (fun r ->
        r.crr_session_id = row.crr_session_id
        && r.crr_hash = row.crr_hash)
      (codemode_repl_blob_ref_all db)
  then Ok ()
  else
    insert db codemode_repl_blob_ref_table
      (codemode_repl_blob_ref_cells row)

let codemode_repl_blob_ref_delete_session_classified db session_id =
  delete_where_classified db codemode_repl_blob_ref_table (function
    | Text s :: _ -> s = session_id
    | _ -> false)

let codemode_repl_blob_ref_delete_session db session_id =
  Result.map_error classified_error_to_string
    (codemode_repl_blob_ref_delete_session_classified db session_id)

(* The classified twin refuses when the source read fails
   instead of copying nothing and reporting [Ok] (the plain
   form below still does). *)
let codemode_repl_blob_ref_copy_session_classified db ~source_id
    ~target_id =
  Result.bind
    (codemode_repl_blob_ref_list_session_classified db source_id)
    (fun rows ->
      List.fold_left
        (fun acc r ->
          Result.bind acc (fun () ->
              codemode_repl_blob_ref_put_classified db
                { crr_session_id = target_id; crr_hash = r.crr_hash }))
        (Ok ()) rows)

let codemode_repl_blob_ref_copy_session db ~source_id ~target_id =
  codemode_repl_blob_ref_list_session db source_id
  |> List.fold_left
       (fun acc r ->
         Result.bind acc (fun () ->
             codemode_repl_blob_ref_put db
               { crr_session_id = target_id; crr_hash = r.crr_hash }))
       (Ok ())

(* GC: blob rows no ref names any more.  The classified
   twin refuses when the ref read fails and deletes
   nothing; the plain form below still reads a failed ref
   table as "no references" and deletes every blob. *)
let codemode_repl_blob_delete_unreferenced_classified db =
  Result.bind (codemode_repl_blob_ref_all_classified db)
    (fun refs ->
      let referenced = List.map (fun r -> r.crr_hash) refs in
      delete_where_classified db codemode_repl_blob_table (function
        | Text hash :: _ -> not (List.mem hash referenced)
        | _ -> false))

let codemode_repl_blob_delete_unreferenced db =
  let referenced =
    List.map (fun r -> r.crr_hash) (codemode_repl_blob_ref_all db)
  in
  delete_where db codemode_repl_blob_table (function
    | Text hash :: _ -> not (List.mem hash referenced)
    | _ -> false)



let codemode_repl_session_init db =
  p15_init db codemode_repl_session_table
    codemode_repl_session_columns

type codemode_repl_session_row = {
  crs_session_id : string;
  crs_visible_seq : int64;
  crs_root_blob : string;
  crs_bytes : int64;
  crs_metadata : string option;
  crs_updated : int64;
}

let codemode_repl_session_cells r =
  [ Text r.crs_session_id; Int r.crs_visible_seq;
    Text r.crs_root_blob; Int r.crs_bytes; p15_opt r.crs_metadata;
    Int r.crs_updated ]

let codemode_repl_session_row_of_cells = function
  | [ Text session_id; Int visible_seq; Text root_blob; Int bytes;
      metadata; Int updated ] ->
      Some
        { crs_session_id = session_id;
          crs_visible_seq = visible_seq; crs_root_blob = root_blob;
          crs_bytes = bytes; crs_metadata = p15_unopt metadata;
          crs_updated = updated }
  | _ -> None

let codemode_repl_session_all_classified db =
  p15_all_classified db codemode_repl_session_table
    codemode_repl_session_row_of_cells

let codemode_repl_session_all db =
  match codemode_repl_session_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let codemode_repl_session_get_classified db session_id =
  keyed_first_classified db codemode_repl_session_table
    "session_id" (Text session_id)
    (fun cells ->
      match codemode_repl_session_row_of_cells cells with
      | Some r when r.crs_session_id = session_id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.crs_session_id = session_id))
        (codemode_repl_session_all_classified db))

let codemode_repl_session_get db session_id =
  match codemode_repl_session_get_classified db session_id with
  | Ok v -> v
  | Error _ -> None

let codemode_repl_session_list_classified db =
  Result.map
    (List.sort (fun a b ->
         String.compare a.crs_session_id b.crs_session_id))
    (codemode_repl_session_all_classified db)

let codemode_repl_session_list db =
  match codemode_repl_session_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* repl commit upsert: visible_seq never moves backwards;
   root_blob over the cell bound errors, old row kept.  The
   classified twin refuses when the old-row read fails, so
   the monotonic guard is never silently unguarded; the
   plain form below still swallows that read (its put then
   usually fails on materialize, but an index-only failure
   would let visible_seq move backwards). *)
let codemode_repl_session_commit_classified db row =
  Result.bind
    (codemode_repl_session_get_classified db row.crs_session_id)
    (fun old ->
      let row =
        match old with
        | Some old when old.crs_visible_seq > row.crs_visible_seq ->
            { row with crs_visible_seq = old.crs_visible_seq }
        | _ -> row
      in
      p15_put_classified db codemode_repl_session_table
        (codemode_repl_session_cells row)
        (function
          | Text id :: _ -> id = row.crs_session_id | _ -> false))

let codemode_repl_session_commit db row =
  let row =
    match codemode_repl_session_get db row.crs_session_id with
    | Some old when old.crs_visible_seq > row.crs_visible_seq ->
        { row with crs_visible_seq = old.crs_visible_seq }
    | _ -> row
  in
  p15_put db codemode_repl_session_table
    (codemode_repl_session_cells row)
    (function Text id :: _ -> id = row.crs_session_id | _ -> false)

(* fork copy: exact row under the target id *)
let codemode_repl_session_put_classified db row =
  p15_put_classified db codemode_repl_session_table
    (codemode_repl_session_cells row)
    (function Text id :: _ -> id = row.crs_session_id | _ -> false)

let codemode_repl_session_put db row =
  Result.map_error classified_error_to_string
    (codemode_repl_session_put_classified db row)

let codemode_repl_session_delete_classified db session_id =
  p15_delete_classified db codemode_repl_session_table (function
    | Text k :: _ -> k = session_id
    | _ -> false)

let codemode_repl_session_delete db session_id =
  Result.map_error classified_error_to_string
    (codemode_repl_session_delete_classified db session_id)

(* ---- session_part (phase 17) ----

   session_part(message_id, session_id, ordinal, type, call_id,
   time_created, time_updated, data), PK (message_id, ordinal);
   FKs message_id -> session_message(id) and session_id ->
   session_v2(id), both ON DELETE CASCADE in sqlite, are not
   enforced here: delete_message / delete_session in
   sqlite_store (and Session_part_store) are the explicit
   compensations, like codemode_repl in phase 16.  Real SQL
   callers are sqlite_store's message paths (append/update/
   save split assistant parts into rows, envelope keeps
   content: []; decode merges rows ahead of inline content;
   delete/remove clean up), stats_tools' tool union and
   session_search's FTS view/triggers (both still sqlite;
   the duck degraded scan reads part rows directly).
   Phase 6 stored assistant parts inline in session_message
   data with no part rows; phase 17 writes split rows exactly
   like sqlite, and decode still merges inline content after
   part rows, so pre-phase-17 duck rows stay readable and are
   rewritten split on the next update/save.  data is unbounded
   text in sqlite; on duck it is a Text cell under the 1MiB
   cell bound -- over-bound writes error honestly and keep
   the old rows, never truncate. *)



let session_part_init db =
  p15_init db session_part_table session_part_columns

type session_part_row = {
  sp_message_id : string;
  sp_session_id : string;
  sp_ordinal : int;
  sp_type : string;
  sp_call_id : string option;
  sp_created : int64;
  sp_updated : int64;
  sp_data : string;
}

let session_part_cells r =
  [ Text r.sp_message_id; Text r.sp_session_id;
    Int (Int64.of_int r.sp_ordinal); Text r.sp_type;
    p15_opt r.sp_call_id; Int r.sp_created; Int r.sp_updated;
    Text r.sp_data ]

let session_part_row_of_cells = function
  | [ Text message_id; Text session_id; Int ordinal; Text type_;
      call_id; Int created; Int updated; Text data ] ->
      Some
        { sp_message_id = message_id; sp_session_id = session_id;
          sp_ordinal = Int64.to_int ordinal; sp_type = type_;
          sp_call_id = p15_unopt call_id; sp_created = created;
          sp_updated = updated; sp_data = data }
  | _ -> None

let session_part_all_classified db =
  p15_all_classified db session_part_table session_part_row_of_cells

let session_part_all db =
  match session_part_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Header row count only: no segment is read, so segment
   corruption / a deleted base file stay invisible here
   (the count still answers); the classified form only
   separates a missing table from a genuinely empty one. *)
let session_part_count_classified db =
  match find_table db session_part_table with
  | None ->
      Error
        (classified Other_error
           ("no such table: " ^ session_part_table))
  | Some t -> Ok t.row_count

let session_part_count db =
  match session_part_count_classified db with
  | Ok n -> n
  | Error _ -> 0

let session_part_same_pk row = function
  | Text message_id :: _ :: Int ordinal :: _ ->
      message_id = row.sp_message_id
      && Int64.to_int ordinal = row.sp_ordinal
  | _ -> false

let session_part_get_classified db message_id ordinal =
  keyed_first_classified db session_part_table "message_id"
    (Text message_id)
    (fun cells ->
      match session_part_row_of_cells cells with
      | Some r
        when r.sp_message_id = message_id && r.sp_ordinal = ordinal ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r ->
             r.sp_message_id = message_id && r.sp_ordinal = ordinal))
        (session_part_all_classified db))

let session_part_get db message_id ordinal =
  match session_part_get_classified db message_id ordinal with
  | Ok v -> v
  | Error _ -> None

(* decode order: ordinal ASC for one message *)
let session_part_list_message_classified db message_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.sp_message_id = message_id)
      |> List.sort (fun a b -> compare a.sp_ordinal b.sp_ordinal))
    (keyed_list_classified db session_part_table "message_id"
       (Text message_id) session_part_row_of_cells (fun () ->
         scan_list_by_classified db session_part_table "message_id"
           message_id session_part_row_of_cells))

let session_part_list_message db message_id =
  match session_part_list_message_classified db message_id with
  | Ok rows -> rows
  | Error _ -> []

(* index order (session_id, message_id, ordinal) *)
let session_part_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.sp_session_id = session_id)
      |> List.sort (fun a b ->
             match String.compare a.sp_message_id b.sp_message_id with
             | 0 -> compare a.sp_ordinal b.sp_ordinal
             | n -> n))
    (keyed_list_classified db session_part_table "session_id"
       (Text session_id) session_part_row_of_cells (fun () ->
         scan_list_by_classified db session_part_table "session_id"
           session_id session_part_row_of_cells))

let session_part_list_session db session_id =
  match session_part_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

let session_part_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match String.compare a.sp_session_id b.sp_session_id with
         | 0 -> (
             match String.compare a.sp_message_id b.sp_message_id with
             | 0 -> compare a.sp_ordinal b.sp_ordinal
             | n -> n)
         | n -> n))
    (session_part_all_classified db)

let session_part_list db =
  match session_part_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Phase 104: session_part domain-write classified twins.
   Kind at the raise site, historical message verbatim.
   Two plain forms keep swallowing shapes the twins refuse:
   [session_part_insert_unchecked] appends to the lazy
   overlay without materializing its own table, so a
   corrupt segment (or a duplicate PK) still answers Ok;
   [session_part_replace_message] counts old rows through
   the swallowing list getter.  Their twins materialize /
   read classified first and write nothing on failure.
   The other five plain forms are string wrappers of the
   twins, byte-identical messages. *)

(* plain INSERT (part_insert_sql): duplicate PK is an honest
   error, over-bound data errors and writes nothing *)
let session_part_insert_classified db row =
  p15_insert_classified db session_part_table
    (session_part_cells row) (session_part_same_pk row)
    "session_part.message_id, session_part.ordinal"

let session_part_insert db row =
  Result.map_error classified_error_to_string
    (session_part_insert_classified db row)

(* Insert without the duplicate scan; caller has pre-validated
   PK uniqueness and the row bound (append/save rewrite).
   The twin still materializes the table first, so corrupt /
   unreadable segments refuse instead of blind-appending. *)
let session_part_insert_unchecked_classified db row =
  match check_cells_classified (session_part_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match materialize_table_classified db session_part_table with
      | Error _ as e -> e
      | Ok () ->
          insert_classified db session_part_table
            (session_part_cells row))

let session_part_insert_unchecked db row =
  match check_cells (session_part_cells row) with
  | Error _ as e -> e
  | Ok () -> insert db session_part_table (session_part_cells row)

(* INSERT OR REPLACE by PK; over-bound data keeps the old row *)
let session_part_put_classified db row =
  p15_put_classified db session_part_table (session_part_cells row)
    (session_part_same_pk row)

let session_part_put db row =
  Result.map_error classified_error_to_string
    (session_part_put_classified db row)

let session_part_delete_classified db message_id ordinal =
  p15_delete_classified db session_part_table (function
    | Text m :: _ :: Int o :: _ ->
        m = message_id && Int64.to_int o = ordinal
    | _ -> false)

let session_part_delete db message_id ordinal =
  Result.map_error classified_error_to_string
    (session_part_delete_classified db message_id ordinal)

(* FK CASCADE compensation: message delete *)
let session_part_delete_message_classified db message_id =
  delete_where_classified db session_part_table (function
    | Text m :: _ -> m = message_id | _ -> false)

let session_part_delete_message db message_id =
  Result.map_error classified_error_to_string
    (session_part_delete_message_classified db message_id)

(* FK CASCADE compensation: session delete *)
let session_part_delete_session_classified db session_id =
  delete_where_classified db session_part_table (function
    | _ :: Text s :: _ -> s = session_id | _ -> false)

let session_part_delete_session db session_id =
  Result.map_error classified_error_to_string
    (session_part_delete_session_classified db session_id)

(* update_message shape: replace every part row of one message.
   All rows are validated (cells, duplicate ordinals, row
   bound) before the old rows are touched, so a rejected
   replace keeps the old rows whole. *)
let session_part_replace_message db ~message_id rows =
  let rec validate seen = function
    | [] -> Ok ()
    | row :: rest ->
        if row.sp_message_id <> message_id then
          Error "session_part row message_id mismatch"
        else if List.mem row.sp_ordinal seen then
          Error
            "UNIQUE constraint failed: session_part.message_id, \
             session_part.ordinal"
        else (
          (* FK parents are checked here, before the old rows
             are deleted, so a rejected replace keeps them *)
          match
            Result.bind
              (check_cells (session_part_cells row))
              (fun () ->
                fk_check_row db session_part_table
                  session_part_columns (session_part_cells row))
          with
          | Error _ as e -> e
          | Ok () -> validate (row.sp_ordinal :: seen) rest)
  in
  match validate [] rows with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_part_table with
      | None -> Error ("no such table: " ^ session_part_table)
      | Some t ->
          let old =
            List.length (session_part_list_message db message_id)
          in
          if t.row_count - old + List.length rows > max_rows then
            Error ("over " ^ string_of_int max_rows ^ " rows")
          else
            let ( let* ) = Result.bind in
            let* _ = session_part_delete_message db message_id in
            List.fold_left
              (fun acc row ->
                Result.bind acc (fun () ->
                    session_part_insert_unchecked db row))
              (Ok ()) rows)

(* Classified twin of the replace above: same validation
   order (mismatch / duplicate ordinal / cell bound / FK,
   all [Other_error] except a corrupt/io parent read), but
   the old-row count comes from the classified list getter
   and the delete/reinsert steps are the classified forms,
   so a corrupt or unreadable segment refuses before any
   row is touched.  The plain form keeps its historical
   swallowing count. *)
let session_part_replace_message_classified db ~message_id rows =
  let rec validate seen = function
    | [] -> Ok ()
    | row :: rest ->
        if row.sp_message_id <> message_id then
          Error
            (classified Other_error
               "session_part row message_id mismatch")
        else if List.mem row.sp_ordinal seen then
          Error
            (classified Other_error
               "UNIQUE constraint failed: session_part.message_id, \
                session_part.ordinal")
        else (
          match
            Result.bind
              (check_cells_classified (session_part_cells row))
              (fun () ->
                fk_check_row_classified db session_part_table
                  session_part_columns (session_part_cells row))
          with
          | Error _ as e -> e
          | Ok () -> validate (row.sp_ordinal :: seen) rest)
  in
  match validate [] rows with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_part_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ session_part_table))
      | Some t -> (
          match session_part_list_message_classified db message_id with
          | Error _ as e -> e
          | Ok old_rows ->
              if
                t.row_count - List.length old_rows + List.length rows
                > max_rows
              then
                Error
                  (classified Other_error
                     ("over " ^ string_of_int max_rows ^ " rows"))
              else
                let ( let* ) = Result.bind in
                let* _ =
                  session_part_delete_message_classified db message_id
                in
                List.fold_left
                  (fun acc row ->
                    Result.bind acc (fun () ->
                        session_part_insert_unchecked_classified db
                          row))
                  (Ok ()) rows))

(* ---- credential / env_secret semantics (phase 19) ----

   The last two of the 33 schema tables.  credential (9 cols):
   value is the JSON token text; active is 0/1/NULL (legacy
   rows may carry NULL integration_id / active and are skipped
   on read by the caller, exactly like sqlite).  env_secret
   (8 cols): unique (scope_key, name), FK project_id -> project
   ON DELETE CASCADE enforced at the raw row layer since
   phase 24.  Both value cells are unbounded text in sqlite
   and bounded by the 1MiB duck cell bound here: over-bound
   puts error honestly and keep the old row, never truncate
   (a dropped secret would be silent credential loss). *)



let credential_init db = p15_init db credential_table credential_columns

type credential_row = {
  cr_id : string;
  cr_integration_id : string option;
  cr_label : string;
  cr_value : string;
  cr_connector_id : string option;
  cr_method_id : string option;
  cr_active : int64 option;
  cr_created : int64;
  cr_updated : int64;
}

let credential_cells r =
  [ Text r.cr_id; p15_opt r.cr_integration_id; Text r.cr_label;
    Text r.cr_value; p15_opt r.cr_connector_id;
    p15_opt r.cr_method_id; p15_opti r.cr_active; Int r.cr_created;
    Int r.cr_updated ]

let credential_row_of_cells = function
  | [ Text id; integration_id; Text label; Text value; connector_id;
      method_id; active; Int created; Int updated ] ->
      Some
        { cr_id = id; cr_integration_id = p15_unopt integration_id;
          cr_label = label; cr_value = value;
          cr_connector_id = p15_unopt connector_id;
          cr_method_id = p15_unopt method_id;
          cr_active = p15_unopti active; cr_created = created;
          cr_updated = updated }
  | _ -> None

let credential_all_classified db =
  p15_all_classified db credential_table credential_row_of_cells

let credential_all db =
  match credential_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let credential_get_classified db id =
  keyed_first_classified db credential_table "id" (Text id)
    (fun cells ->
      match credential_row_of_cells cells with
      | Some r when r.cr_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.cr_id = id))
        (credential_all_classified db))

let credential_get db id =
  match credential_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* INSERT OR REPLACE by id, preserving row position. *)
(* phase 42: rows of one integration through the gated
   keyed path (domain credential list/active), insertion
   order; scan fallback as the other getters *)
let credential_list_integration_classified db integration_id =
  keyed_list_classified db credential_table "integration_id"
    (Text integration_id) credential_row_of_cells
    (fun () ->
      Result.map
        (List.filter
           (fun r -> r.cr_integration_id = Some integration_id))
        (credential_all_classified db))

let credential_list_integration db integration_id =
  match credential_list_integration_classified db integration_id with
  | Ok rows -> rows
  | Error _ -> []

let credential_put_classified db row =
  p15_put_classified db credential_table (credential_cells row)
    (fun cells ->
      match credential_row_of_cells cells with
      | Some r -> r.cr_id = row.cr_id
      | None -> false)

let credential_put db row =
  Result.map_error classified_error_to_string
    (credential_put_classified db row)

let credential_delete_classified db id =
  p15_delete_classified db credential_table (fun cells ->
      match credential_row_of_cells cells with
      | Some r -> r.cr_id = id
      | None -> false)

let credential_delete db id =
  Result.map_error classified_error_to_string
    (credential_delete_classified db id)



let env_secret_init db = p15_init db env_secret_table env_secret_columns

type env_secret_row = {
  es_id : string;
  es_name : string;
  es_scope : string;
  es_scope_key : string;
  es_project_id : string option;
  es_value : string;
  es_created : int64;
  es_updated : int64;
}

let env_secret_cells r =
  [ Text r.es_id; Text r.es_name; Text r.es_scope;
    Text r.es_scope_key; p15_opt r.es_project_id; Text r.es_value;
    Int r.es_created; Int r.es_updated ]

let env_secret_row_of_cells = function
  | [ Text id; Text name; Text scope; Text scope_key; project_id;
      Text value; Int created; Int updated ] ->
      Some
        { es_id = id; es_name = name; es_scope = scope;
          es_scope_key = scope_key;
          es_project_id = p15_unopt project_id; es_value = value;
          es_created = created; es_updated = updated }
  | _ -> None

let env_secret_all_classified db =
  p15_all_classified db env_secret_table env_secret_row_of_cells

let env_secret_all db =
  match env_secret_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let env_secret_get_key_classified db scope_key name =
  keyed_first_classified db env_secret_table "scope_key"
    (Text scope_key)
    (fun cells ->
      match env_secret_row_of_cells cells with
      | Some r
        when r.es_scope_key = scope_key && r.es_name = name ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r ->
             r.es_scope_key = scope_key && r.es_name = name))
        (env_secret_all_classified db))

let env_secret_get_key db scope_key name =
  match env_secret_get_key_classified db scope_key name with
  | Ok v -> v
  | Error _ -> None

(* Replace by the unique (scope_key, name) key, preserving row
   position; a row with the same id under another key is also
   replaced (sqlite PK conflict would error; the dispatch
   layer pre-checks and reports instead). *)
let env_secret_put_classified db row =
  p15_put_classified db env_secret_table (env_secret_cells row)
    (fun cells ->
      match env_secret_row_of_cells cells with
      | Some r ->
          (r.es_scope_key = row.es_scope_key && r.es_name = row.es_name)
          || r.es_id = row.es_id
      | None -> false)

let env_secret_put db row =
  Result.map_error classified_error_to_string
    (env_secret_put_classified db row)

let env_secret_delete_classified db scope_key name =
  p15_delete_classified db env_secret_table (fun cells ->
      match env_secret_row_of_cells cells with
      | Some r -> r.es_scope_key = scope_key && r.es_name = name
      | None -> false)

let env_secret_delete db scope_key name =
  Result.map_error classified_error_to_string
    (env_secret_delete_classified db scope_key name)

(* FK CASCADE compensation: deleting a project drops its
   project-scoped secret rows when the caller asks. *)
let env_secret_delete_project_classified db project_id =
  p15_delete_classified db env_secret_table (fun cells ->
      match env_secret_row_of_cells cells with
      | Some r -> r.es_project_id = Some project_id
      | None -> false)

let env_secret_delete_project db project_id =
  Result.map_error classified_error_to_string
    (env_secret_delete_project_classified db project_id)

(* FK parent-row checks (phase 20), kept as dispatch-layer
   early errors inside the shared duck lock.  Since phase 24
   the raw row layer enforces the same checks (see
   [fk_registry] above), so these are belt-and-braces: same
   message, raised before the write is attempted. *)
let fk_project db table id =
  if project_get db id <> None then Ok ()
  else fk_error table "project_id" "project"

let fk_session db table id =
  if session_v2_exists db id then Ok ()
  else fk_error table "session_id" "session_v2"

let fk_message db table id =
  if session_message_get db id <> None then Ok ()
  else fk_error table "message_id" "session_message"

let fk_blob db table hash =
  if blob_get db hash <> None then Ok ()
  else fk_error table "hash" "blob"

let fk_blob_v2 db table id =
  if blob_v2_get db id <> None then Ok ()
  else fk_error table "blob_id" "blob_v2"

let fk_event_sequence db aggregate_id =
  if event_sequence_get db aggregate_id <> None then Ok ()
  else fk_error "event" "aggregate_id" "event_sequence"

let fk_account db id =
  if account_get db id <> None then Ok ()
  else fk_error "account_state" "active_account_id" "account"

(* ---- Phase 84 thread serialization (domain entries) ----
   Same discipline as the Duck_db tail: every db-first
   domain entry point is rebound under [with_db_lock];
   internal callers above use the original bindings. *)

let machine_init db =
  with_db_lock db (fun () -> machine_init db)

let machine_insert_ignore db ~now_ms a2 =
  with_db_lock db (fun () -> machine_insert_ignore db ~now_ms a2)

let machine_insert_ignore_classified db ~now_ms a2 =
  with_db_lock db (fun () ->
      machine_insert_ignore_classified db ~now_ms a2)

let machine_set_key db a1 a2 =
  with_db_lock db (fun () -> machine_set_key db a1 a2)

let machine_set_key_classified db a1 a2 =
  with_db_lock db (fun () -> machine_set_key_classified db a1 a2)

let machine_delete db a1 =
  with_db_lock db (fun () -> machine_delete db a1)

let machine_delete_classified db a1 =
  with_db_lock db (fun () -> machine_delete_classified db a1)

let machine_all db =
  with_db_lock db (fun () -> machine_all db)

let machine_all_classified db =
  with_db_lock db (fun () -> machine_all_classified db)

let account_state_init db =
  with_db_lock db (fun () -> account_state_init db)

let account_state_get db =
  with_db_lock db (fun () -> account_state_get db)

let account_state_get_classified db =
  with_db_lock db (fun () -> account_state_get_classified db)

let account_state_set db a1 a2 =
  with_db_lock db (fun () -> account_state_set db a1 a2)

let account_state_set_classified db a1 a2 =
  with_db_lock db (fun () -> account_state_set_classified db a1 a2)

let account_state_clear db =
  with_db_lock db (fun () -> account_state_clear db)

let account_state_clear_classified db =
  with_db_lock db (fun () -> account_state_clear_classified db)

let account_state_clear_active db a1 =
  with_db_lock db (fun () -> account_state_clear_active db a1)

let account_state_clear_active_classified db a1 =
  with_db_lock db (fun () ->
      account_state_clear_active_classified db a1)

let permission_init db =
  with_db_lock db (fun () -> permission_init db)

let permission_list db a1 =
  with_db_lock db (fun () -> permission_list db a1)

let permission_list_classified db a1 =
  with_db_lock db (fun () -> permission_list_classified db a1)

let permission_insert_ignore db a1 =
  with_db_lock db (fun () -> permission_insert_ignore db a1)

let permission_insert_ignore_classified db a1 =
  with_db_lock db (fun () -> permission_insert_ignore_classified db a1)

let permission_update db ~id ~action ~resource ~now_ms =
  with_db_lock db (fun () -> permission_update db ~id ~action ~resource ~now_ms)

let permission_update_classified db ~id ~action ~resource ~now_ms =
  with_db_lock db (fun () ->
      permission_update_classified db ~id ~action ~resource ~now_ms)

let permission_delete db a1 =
  with_db_lock db (fun () -> permission_delete db a1)

let permission_delete_classified db a1 =
  with_db_lock db (fun () -> permission_delete_classified db a1)

let session_message_init db =
  with_db_lock db (fun () -> session_message_init db)

let session_message_all db =
  with_db_lock db (fun () -> session_message_all db)

let session_message_all_classified db =
  with_db_lock db (fun () -> session_message_all_classified db)

let session_message_index db =
  with_db_lock db (fun () -> session_message_index db)

let session_message_index_add db a1 =
  with_db_lock db (fun () -> session_message_index_add db a1)

let session_message_get db a1 =
  with_db_lock db (fun () -> session_message_get db a1)

let session_message_get_classified db a1 =
  with_db_lock db (fun () -> session_message_get_classified db a1)

let session_message_get_gen db a1 ~cache_empty_on_error =
  with_db_lock db
    (fun () -> session_message_get_gen db a1 ~cache_empty_on_error)

let session_message_seq_of db a1 a2 =
  with_db_lock db (fun () -> session_message_seq_of db a1 a2)

let session_message_list db a1 ?desc ?limit ?type_ a5 =
  with_db_lock db (fun () -> session_message_list db a1 ?desc ?limit ?type_ a5)

let session_message_list_classified db a1 ?desc ?limit ?type_ a5 =
  with_db_lock db (fun () -> session_message_list_classified db a1 ?desc ?limit ?type_ a5)

let session_message_append db ~id ~session_id ~type_ ~created ~data =
  with_db_lock db (fun () -> session_message_append db ~id ~session_id ~type_ ~created ~data)

let session_message_append_classified db ~id ~session_id ~type_ ~created ~data =
  with_db_lock db (fun () -> session_message_append_classified db ~id ~session_id ~type_ ~created ~data)

let session_message_insert db a1 =
  with_db_lock db (fun () -> session_message_insert db a1)

let session_message_insert_classified db a1 =
  with_db_lock db (fun () -> session_message_insert_classified db a1)

let session_message_insert_unchecked db a1 =
  with_db_lock db (fun () -> session_message_insert_unchecked db a1)

let session_message_insert_unchecked_classified db a1 =
  with_db_lock db (fun () -> session_message_insert_unchecked_classified db a1)

let session_message_update db ~session_id ~id ~type_ ~updated ~data =
  with_db_lock db (fun () -> session_message_update db ~session_id ~id ~type_ ~updated ~data)

let session_message_update_classified db ~session_id ~id ~type_ ~updated ~data =
  with_db_lock db (fun () -> session_message_update_classified db ~session_id ~id ~type_ ~updated ~data)

let session_message_delete db a1 =
  with_db_lock db (fun () -> session_message_delete db a1)

let session_message_delete_classified db a1 =
  with_db_lock db (fun () -> session_message_delete_classified db a1)

let session_message_delete_session db a1 =
  with_db_lock db (fun () -> session_message_delete_session db a1)

let session_message_delete_session_classified db a1 =
  with_db_lock db (fun () -> session_message_delete_session_classified db a1)

let session_v2_init db =
  with_db_lock db (fun () -> session_v2_init db)

let session_v2_all db =
  with_db_lock db (fun () -> session_v2_all db)

let session_v2_all_classified db =
  with_db_lock db (fun () -> session_v2_all_classified db)

let session_v2_get db a1 =
  with_db_lock db (fun () -> session_v2_get db a1)

let session_v2_get_classified db a1 =
  with_db_lock db (fun () -> session_v2_get_classified db a1)

let session_v2_exists db a1 =
  with_db_lock db (fun () -> session_v2_exists db a1)

let session_v2_exists_classified db a1 =
  with_db_lock db (fun () -> session_v2_exists_classified db a1)

let session_v2_upsert db a1 =
  with_db_lock db (fun () -> session_v2_upsert db a1)

let session_v2_delete db a1 =
  with_db_lock db (fun () -> session_v2_delete db a1)

let session_v2_touch db a1 a2 =
  with_db_lock db (fun () -> session_v2_touch db a1 a2)

(* Phase 99: session_v2/project write classified twins take
   the same per-db lock as their plain forms. *)

let session_v2_upsert_classified db a1 =
  with_db_lock db (fun () -> session_v2_upsert_classified db a1)

let session_v2_delete_classified db a1 =
  with_db_lock db (fun () -> session_v2_delete_classified db a1)

let session_v2_touch_classified db a1 a2 =
  with_db_lock db (fun () -> session_v2_touch_classified db a1 a2)

let project_init db =
  with_db_lock db (fun () -> project_init db)

let project_all db =
  with_db_lock db (fun () -> project_all db)

let project_all_classified db =
  with_db_lock db (fun () -> project_all_classified db)

let project_get db a1 =
  with_db_lock db (fun () -> project_get db a1)

let project_get_classified db a1 =
  with_db_lock db (fun () -> project_get_classified db a1)

let project_insert_ignore db a1 =
  with_db_lock db (fun () -> project_insert_ignore db a1)

let project_upsert db ~id ~worktree ~vcs ~name ~now_ms =
  with_db_lock db (fun () -> project_upsert db ~id ~worktree ~vcs ~name ~now_ms)

let project_ensure db ~id ~worktree ~now_ms =
  with_db_lock db (fun () -> project_ensure db ~id ~worktree ~now_ms)

let project_delete db a1 =
  with_db_lock db (fun () -> project_delete db a1)

let project_insert_ignore_classified db a1 =
  with_db_lock db (fun () -> project_insert_ignore_classified db a1)

let project_upsert_classified db ~id ~worktree ~vcs ~name ~now_ms =
  with_db_lock db (fun () ->
      project_upsert_classified db ~id ~worktree ~vcs ~name ~now_ms)

let project_ensure_classified db ~id ~worktree ~now_ms =
  with_db_lock db (fun () ->
      project_ensure_classified db ~id ~worktree ~now_ms)

let project_delete_classified db a1 =
  with_db_lock db (fun () -> project_delete_classified db a1)

let workspace_init db =
  with_db_lock db (fun () -> workspace_init db)

let workspace_all db =
  with_db_lock db (fun () -> workspace_all db)

let workspace_all_classified db =
  with_db_lock db (fun () -> workspace_all_classified db)

let workspace_get db a1 =
  with_db_lock db (fun () -> workspace_get db a1)

let workspace_get_classified db a1 =
  with_db_lock db (fun () -> workspace_get_classified db a1)

let workspace_upsert db a1 =
  with_db_lock db (fun () -> workspace_upsert db a1)

let workspace_touch db a1 a2 =
  with_db_lock db (fun () -> workspace_touch db a1 a2)

let workspace_delete db a1 =
  with_db_lock db (fun () -> workspace_delete db a1)

(* Phase 100: workspace/project_directory/worktree/space
   write classified twins take the same per-db lock as
   their plain forms. *)

let workspace_upsert_classified db a1 =
  with_db_lock db (fun () -> workspace_upsert_classified db a1)

let workspace_touch_classified db a1 a2 =
  with_db_lock db (fun () -> workspace_touch_classified db a1 a2)

let workspace_delete_classified db a1 =
  with_db_lock db (fun () -> workspace_delete_classified db a1)

let project_directory_init db =
  with_db_lock db (fun () -> project_directory_init db)

let project_directory_all db =
  with_db_lock db (fun () -> project_directory_all db)

let project_directory_all_classified db =
  with_db_lock db (fun () -> project_directory_all_classified db)

let project_directory_list db a1 =
  with_db_lock db (fun () -> project_directory_list db a1)

let project_directory_list_classified db a1 =
  with_db_lock db (fun () -> project_directory_list_classified db a1)

let project_directory_get db a1 a2 =
  with_db_lock db (fun () -> project_directory_get db a1 a2)

let project_directory_get_classified db a1 a2 =
  with_db_lock db (fun () -> project_directory_get_classified db a1 a2)

let project_directory_upsert db a1 =
  with_db_lock db (fun () -> project_directory_upsert db a1)

let project_directory_insert_ignore db a1 =
  with_db_lock db (fun () -> project_directory_insert_ignore db a1)

let project_directory_delete db a1 a2 =
  with_db_lock db (fun () -> project_directory_delete db a1 a2)

let project_directory_upsert_classified db a1 =
  with_db_lock db (fun () -> project_directory_upsert_classified db a1)

let project_directory_insert_ignore_classified db a1 =
  with_db_lock db
    (fun () -> project_directory_insert_ignore_classified db a1)

let project_directory_delete_classified db a1 a2 =
  with_db_lock db
    (fun () -> project_directory_delete_classified db a1 a2)

let worktree_init db =
  with_db_lock db (fun () -> worktree_init db)

let worktree_all db =
  with_db_lock db (fun () -> worktree_all db)

let worktree_all_classified db =
  with_db_lock db (fun () -> worktree_all_classified db)

let worktree_list db a1 =
  with_db_lock db (fun () -> worktree_list db a1)

let worktree_list_classified db a1 =
  with_db_lock db (fun () -> worktree_list_classified db a1)

let worktree_find db a1 a2 =
  with_db_lock db (fun () -> worktree_find db a1 a2)

let worktree_find_classified db a1 a2 =
  with_db_lock db (fun () -> worktree_find_classified db a1 a2)

let worktree_create db ~project_id ~directory ~strategy ~replace ~now_ms =
  with_db_lock db (fun () -> worktree_create db ~project_id ~directory ~strategy ~replace ~now_ms)

let worktree_delete db a1 a2 =
  with_db_lock db (fun () -> worktree_delete db a1 a2)

let worktree_create_classified db ~project_id ~directory ~strategy
    ~replace ~now_ms =
  with_db_lock db (fun () ->
      worktree_create_classified db ~project_id ~directory ~strategy
        ~replace ~now_ms)

let worktree_delete_classified db a1 a2 =
  with_db_lock db (fun () -> worktree_delete_classified db a1 a2)

let space_init db =
  with_db_lock db (fun () -> space_init db)

let space_all db =
  with_db_lock db (fun () -> space_all db)

let space_all_classified db =
  with_db_lock db (fun () -> space_all_classified db)

let space_get db a1 a2 =
  with_db_lock db (fun () -> space_get db a1 a2)

let space_get_classified db a1 a2 =
  with_db_lock db (fun () -> space_get_classified db a1 a2)

let space_meta_rows db =
  with_db_lock db (fun () -> space_meta_rows db)

let space_meta_rows_classified db =
  with_db_lock db (fun () -> space_meta_rows_classified db)

let space_data_rows db =
  with_db_lock db (fun () -> space_data_rows db)

let space_data_rows_classified db =
  with_db_lock db (fun () -> space_data_rows_classified db)

let space_upsert db a1 =
  with_db_lock db (fun () -> space_upsert db a1)

let space_upsert_batch db a1 =
  with_db_lock db (fun () -> space_upsert_batch db a1)

let space_insert_ignore db a1 =
  with_db_lock db (fun () -> space_insert_ignore db a1)

let space_set_value db ~space ~key ~value =
  with_db_lock db (fun () -> space_set_value db ~space ~key ~value)

let space_purge_tombstones db ~space ~highest =
  with_db_lock db (fun () -> space_purge_tombstones db ~space ~highest)

let space_upsert_classified db a1 =
  with_db_lock db (fun () -> space_upsert_classified db a1)

let space_upsert_batch_classified db a1 =
  with_db_lock db (fun () -> space_upsert_batch_classified db a1)

let space_insert_ignore_classified db a1 =
  with_db_lock db (fun () -> space_insert_ignore_classified db a1)

let space_set_value_classified db ~space ~key ~value =
  with_db_lock db (fun () ->
      space_set_value_classified db ~space ~key ~value)

let space_purge_tombstones_classified db ~space ~highest =
  with_db_lock db (fun () ->
      space_purge_tombstones_classified db ~space ~highest)

let instruction_entry_init db =
  with_db_lock db (fun () -> instruction_entry_init db)

let instruction_entry_all db =
  with_db_lock db (fun () -> instruction_entry_all db)

let instruction_entry_all_classified db =
  with_db_lock db (fun () -> instruction_entry_all_classified db)

let instruction_entry_list db a1 =
  with_db_lock db (fun () -> instruction_entry_list db a1)

let instruction_entry_list_classified db a1 =
  with_db_lock db (fun () -> instruction_entry_list_classified db a1)

let instruction_entry_get db a1 a2 =
  with_db_lock db (fun () -> instruction_entry_get db a1 a2)

let instruction_entry_get_classified db a1 a2 =
  with_db_lock db (fun () -> instruction_entry_get_classified db a1 a2)

let instruction_entry_upsert db a1 =
  with_db_lock db (fun () -> instruction_entry_upsert db a1)

(* Phase 96: instruction-write classified twins take the
   same per-db lock as their plain forms. *)

let instruction_entry_upsert_classified db a1 =
  with_db_lock db (fun () -> instruction_entry_upsert_classified db a1)

let instruction_entry_insert_ignore db a1 =
  with_db_lock db (fun () -> instruction_entry_insert_ignore db a1)

let instruction_entry_insert_ignore_classified db a1 =
  with_db_lock db (fun () ->
      instruction_entry_insert_ignore_classified db a1)

let instruction_entry_copy_session db ~parent_id ~child_id ~now_ms =
  with_db_lock db (fun () -> instruction_entry_copy_session db ~parent_id ~child_id ~now_ms)

let instruction_entry_copy_session_classified db ~parent_id ~child_id
    ~now_ms =
  with_db_lock db (fun () ->
      instruction_entry_copy_session_classified db ~parent_id
        ~child_id ~now_ms)

let instruction_entry_delete_session db a1 =
  with_db_lock db (fun () -> instruction_entry_delete_session db a1)

let instruction_entry_delete_session_classified db a1 =
  with_db_lock db (fun () ->
      instruction_entry_delete_session_classified db a1)

let instruction_state_init db =
  with_db_lock db (fun () -> instruction_state_init db)

let instruction_state_all db =
  with_db_lock db (fun () -> instruction_state_all db)

let instruction_state_all_classified db =
  with_db_lock db (fun () -> instruction_state_all_classified db)

let instruction_state_get db a1 =
  with_db_lock db (fun () -> instruction_state_get db a1)

let instruction_state_get_classified db a1 =
  with_db_lock db (fun () -> instruction_state_get_classified db a1)

let instruction_state_save_current db a1 a2 =
  with_db_lock db (fun () -> instruction_state_save_current db a1 a2)

let instruction_state_save_current_classified db a1 a2 =
  with_db_lock db (fun () ->
      instruction_state_save_current_classified db a1 a2)

let instruction_state_advance db a1 a2 =
  with_db_lock db (fun () -> instruction_state_advance db a1 a2)

let instruction_state_advance_classified db a1 a2 =
  with_db_lock db (fun () ->
      instruction_state_advance_classified db a1 a2)

let instruction_state_insert_ignore db a1 =
  with_db_lock db (fun () -> instruction_state_insert_ignore db a1)

let instruction_state_insert_ignore_classified db a1 =
  with_db_lock db (fun () ->
      instruction_state_insert_ignore_classified db a1)

let instruction_state_delete_session db a1 =
  with_db_lock db (fun () -> instruction_state_delete_session db a1)

let instruction_state_delete_session_classified db a1 =
  with_db_lock db (fun () ->
      instruction_state_delete_session_classified db a1)

let session_inbox_init db =
  with_db_lock db (fun () -> session_inbox_init db)

let session_inbox_all db =
  with_db_lock db (fun () -> session_inbox_all db)

let session_inbox_all_classified db =
  with_db_lock db (fun () -> session_inbox_all_classified db)

let session_inbox_list db =
  with_db_lock db (fun () -> session_inbox_list db)

let session_inbox_list_classified db =
  with_db_lock db (fun () -> session_inbox_list_classified db)

let session_inbox_get db a1 =
  with_db_lock db (fun () -> session_inbox_get db a1)

let session_inbox_get_classified db a1 =
  with_db_lock db (fun () -> session_inbox_get_classified db a1)

let session_inbox_insert_ignore db a1 =
  with_db_lock db (fun () -> session_inbox_insert_ignore db a1)

(* Phase 102: session_inbox/job write classified twins take
   the same per-db lock as their plain forms. *)

let session_inbox_insert_ignore_classified db a1 =
  with_db_lock db (fun () -> session_inbox_insert_ignore_classified db a1)

let session_inbox_delete db a1 =
  with_db_lock db (fun () -> session_inbox_delete db a1)

let session_inbox_delete_classified db a1 =
  with_db_lock db (fun () -> session_inbox_delete_classified db a1)

let session_inbox_set_delivery db a1 a2 =
  with_db_lock db (fun () -> session_inbox_set_delivery db a1 a2)

let session_inbox_set_delivery_classified db a1 a2 =
  with_db_lock db (fun () -> session_inbox_set_delivery_classified db a1 a2)

let session_inbox_set_wake db ~session_id ~id =
  with_db_lock db (fun () -> session_inbox_set_wake db ~session_id ~id)

let session_inbox_set_wake_classified db ~session_id ~id =
  with_db_lock db
    (fun () -> session_inbox_set_wake_classified db ~session_id ~id)

let session_inbox_delete_session db a1 =
  with_db_lock db (fun () -> session_inbox_delete_session db a1)

let session_inbox_delete_session_classified db a1 =
  with_db_lock db (fun () -> session_inbox_delete_session_classified db a1)

let instruction_blob_init db =
  with_db_lock db (fun () -> instruction_blob_init db)

let instruction_blob_all db =
  with_db_lock db (fun () -> instruction_blob_all db)

let instruction_blob_all_classified db =
  with_db_lock db (fun () -> instruction_blob_all_classified db)

let instruction_blob_get db a1 =
  with_db_lock db (fun () -> instruction_blob_get db a1)

let instruction_blob_get_classified db a1 =
  with_db_lock db (fun () -> instruction_blob_get_classified db a1)

let instruction_blob_put db a1 =
  with_db_lock db (fun () -> instruction_blob_put db a1)

let instruction_blob_put_classified db a1 =
  with_db_lock db (fun () -> instruction_blob_put_classified db a1)

let job_init db =
  with_db_lock db (fun () -> job_init db)

let job_all db =
  with_db_lock db (fun () -> job_all db)

let job_all_classified db =
  with_db_lock db (fun () -> job_all_classified db)

let job_get db a1 =
  with_db_lock db (fun () -> job_get db a1)

let job_get_classified db a1 =
  with_db_lock db (fun () -> job_get_classified db a1)

let job_list_session db a1 =
  with_db_lock db (fun () -> job_list_session db a1)

let job_list_session_classified db a1 =
  with_db_lock db (fun () -> job_list_session_classified db a1)

let job_insert db a1 =
  with_db_lock db (fun () -> job_insert db a1)

let job_insert_classified db a1 =
  with_db_lock db (fun () -> job_insert_classified db a1)

let job_upsert db a1 =
  with_db_lock db (fun () -> job_upsert db a1)

let job_upsert_classified db a1 =
  with_db_lock db (fun () -> job_upsert_classified db a1)

let job_update db a1 ~status ~output ~error ~now_ms =
  with_db_lock db (fun () -> job_update db a1 ~status ~output ~error ~now_ms)

let job_update_classified db a1 ~status ~output ~error ~now_ms =
  with_db_lock db
    (fun () -> job_update_classified db a1 ~status ~output ~error ~now_ms)

let job_delete db a1 =
  with_db_lock db (fun () -> job_delete db a1)

let job_delete_classified db a1 =
  with_db_lock db (fun () -> job_delete_classified db a1)

let job_delete_session db a1 =
  with_db_lock db (fun () -> job_delete_session db a1)

let job_delete_session_classified db a1 =
  with_db_lock db (fun () -> job_delete_session_classified db a1)

let account_init db =
  with_db_lock db (fun () -> account_init db)

let account_all db =
  with_db_lock db (fun () -> account_all db)

let account_all_classified db =
  with_db_lock db (fun () -> account_all_classified db)

let account_get db a1 =
  with_db_lock db (fun () -> account_get db a1)

let account_get_classified db a1 =
  with_db_lock db (fun () -> account_get_classified db a1)

let account_list db =
  with_db_lock db (fun () -> account_list db)

let account_list_classified db =
  with_db_lock db (fun () -> account_list_classified db)

let account_insert db a1 =
  with_db_lock db (fun () -> account_insert db a1)

let account_insert_classified db a1 =
  with_db_lock db (fun () -> account_insert_classified db a1)

let account_upsert db a1 =
  with_db_lock db (fun () -> account_upsert db a1)

let account_upsert_classified db a1 =
  with_db_lock db (fun () -> account_upsert_classified db a1)

let account_delete db a1 =
  with_db_lock db (fun () -> account_delete db a1)

let account_delete_classified db a1 =
  with_db_lock db (fun () -> account_delete_classified db a1)

let control_account_init db =
  with_db_lock db (fun () -> control_account_init db)

let control_account_all db =
  with_db_lock db (fun () -> control_account_all db)

let control_account_all_classified db =
  with_db_lock db (fun () -> control_account_all_classified db)

let control_account_get db a1 a2 =
  with_db_lock db (fun () -> control_account_get db a1 a2)

let control_account_get_classified db a1 a2 =
  with_db_lock db (fun () -> control_account_get_classified db a1 a2)

let control_account_list db =
  with_db_lock db (fun () -> control_account_list db)

let control_account_list_classified db =
  with_db_lock db (fun () -> control_account_list_classified db)

let control_account_insert db a1 =
  with_db_lock db (fun () -> control_account_insert db a1)

let control_account_insert_classified db a1 =
  with_db_lock db (fun () -> control_account_insert_classified db a1)

let control_account_upsert db a1 =
  with_db_lock db (fun () -> control_account_upsert db a1)

let control_account_upsert_classified db a1 =
  with_db_lock db (fun () -> control_account_upsert_classified db a1)

let control_account_set_active db a1 a2 =
  with_db_lock db (fun () -> control_account_set_active db a1 a2)

let control_account_set_active_classified db a1 a2 =
  with_db_lock db (fun () ->
      control_account_set_active_classified db a1 a2)

let control_account_delete db a1 a2 =
  with_db_lock db (fun () -> control_account_delete db a1 a2)

let control_account_delete_classified db a1 a2 =
  with_db_lock db (fun () -> control_account_delete_classified db a1 a2)

let event_init db =
  with_db_lock db (fun () -> event_init db)

let event_all db =
  with_db_lock db (fun () -> event_all db)

let event_all_classified db =
  with_db_lock db (fun () -> event_all_classified db)

let event_get db a1 =
  with_db_lock db (fun () -> event_get db a1)

let event_get_classified db a1 =
  with_db_lock db (fun () -> event_get_classified db a1)

let event_list_aggregate db a1 =
  with_db_lock db (fun () -> event_list_aggregate db a1)

let event_list_aggregate_classified db a1 =
  with_db_lock db (fun () -> event_list_aggregate_classified db a1)

let event_insert db a1 =
  with_db_lock db (fun () -> event_insert db a1)

(* Phase 103: event/session_asset write classified twins
   take the same per-db lock as their plain forms. *)

let event_insert_classified db a1 =
  with_db_lock db (fun () -> event_insert_classified db a1)

let event_delete db a1 =
  with_db_lock db (fun () -> event_delete db a1)

let event_delete_classified db a1 =
  with_db_lock db (fun () -> event_delete_classified db a1)

let event_delete_aggregate db a1 =
  with_db_lock db (fun () -> event_delete_aggregate db a1)

let event_delete_aggregate_classified db a1 =
  with_db_lock db (fun () -> event_delete_aggregate_classified db a1)

let event_delete_all db =
  with_db_lock db (fun () -> event_delete_all db)

let event_delete_all_classified db =
  with_db_lock db (fun () -> event_delete_all_classified db)

let session_asset_init db =
  with_db_lock db (fun () -> session_asset_init db)

let session_asset_all db =
  with_db_lock db (fun () -> session_asset_all db)

let session_asset_all_classified db =
  with_db_lock db (fun () -> session_asset_all_classified db)

let session_asset_get db a1 =
  with_db_lock db (fun () -> session_asset_get db a1)

let session_asset_get_classified db a1 =
  with_db_lock db (fun () -> session_asset_get_classified db a1)

let session_asset_list_session db a1 =
  with_db_lock db (fun () -> session_asset_list_session db a1)

let session_asset_list_session_classified db a1 =
  with_db_lock db (fun () -> session_asset_list_session_classified db a1)

let session_asset_put db a1 =
  with_db_lock db (fun () -> session_asset_put db a1)

let session_asset_put_classified db a1 =
  with_db_lock db (fun () -> session_asset_put_classified db a1)

let session_asset_delete db a1 =
  with_db_lock db (fun () -> session_asset_delete db a1)

let session_asset_delete_classified db a1 =
  with_db_lock db (fun () -> session_asset_delete_classified db a1)

let session_asset_delete_session db a1 =
  with_db_lock db (fun () -> session_asset_delete_session db a1)

let session_asset_delete_session_classified db a1 =
  with_db_lock db (fun () -> session_asset_delete_session_classified db a1)

let session_asset_delete_message db a1 =
  with_db_lock db (fun () -> session_asset_delete_message db a1)

let session_asset_delete_message_classified db a1 =
  with_db_lock db (fun () -> session_asset_delete_message_classified db a1)

let session_asset_clear_blob db a1 =
  with_db_lock db (fun () -> session_asset_clear_blob db a1)

let session_asset_clear_blob_classified db a1 =
  with_db_lock db (fun () -> session_asset_clear_blob_classified db a1)

let artifact_init db =
  with_db_lock db (fun () -> artifact_init db)

let artifact_all db =
  with_db_lock db (fun () -> artifact_all db)

let artifact_all_classified db =
  with_db_lock db (fun () -> artifact_all_classified db)

let artifact_get db a1 =
  with_db_lock db (fun () -> artifact_get db a1)

let artifact_get_classified db a1 =
  with_db_lock db (fun () -> artifact_get_classified db a1)

let artifact_list db =
  with_db_lock db (fun () -> artifact_list db)

let artifact_list_classified db =
  with_db_lock db (fun () -> artifact_list_classified db)

(* Phase 105: p15 domain-write classified twins take the
   same per-db lock as their plain forms. *)

let artifact_put db a1 =
  with_db_lock db (fun () -> artifact_put db a1)

let artifact_put_classified db a1 =
  with_db_lock db (fun () -> artifact_put_classified db a1)

let artifact_delete db a1 =
  with_db_lock db (fun () -> artifact_delete db a1)

let artifact_delete_classified db a1 =
  with_db_lock db (fun () -> artifact_delete_classified db a1)

let automation_init db =
  with_db_lock db (fun () -> automation_init db)

let automation_all db =
  with_db_lock db (fun () -> automation_all db)

let automation_all_classified db =
  with_db_lock db (fun () -> automation_all_classified db)

let automation_get db a1 =
  with_db_lock db (fun () -> automation_get db a1)

let automation_get_classified db a1 =
  with_db_lock db (fun () -> automation_get_classified db a1)

let automation_list db =
  with_db_lock db (fun () -> automation_list db)

let automation_list_classified db =
  with_db_lock db (fun () -> automation_list_classified db)

let automation_put db a1 =
  with_db_lock db (fun () -> automation_put db a1)

let automation_put_classified db a1 =
  with_db_lock db (fun () -> automation_put_classified db a1)

let automation_delete db a1 =
  with_db_lock db (fun () -> automation_delete db a1)

let automation_delete_classified db a1 =
  with_db_lock db (fun () -> automation_delete_classified db a1)

let blob_init db =
  with_db_lock db (fun () -> blob_init db)

let blob_all db =
  with_db_lock db (fun () -> blob_all db)

let blob_all_classified db =
  with_db_lock db (fun () -> blob_all_classified db)

let blob_get db a1 =
  with_db_lock db (fun () -> blob_get db a1)

let blob_get_classified db a1 =
  with_db_lock db (fun () -> blob_get_classified db a1)

let blob_list db =
  with_db_lock db (fun () -> blob_list db)

let blob_list_classified db =
  with_db_lock db (fun () -> blob_list_classified db)

let blob_put db a1 =
  with_db_lock db (fun () -> blob_put db a1)

let blob_put_classified db a1 =
  with_db_lock db (fun () -> blob_put_classified db a1)

let blob_delete db a1 =
  with_db_lock db (fun () -> blob_delete db a1)

let blob_delete_classified db a1 =
  with_db_lock db (fun () -> blob_delete_classified db a1)

let blob_ref_init db =
  with_db_lock db (fun () -> blob_ref_init db)

let blob_ref_all db =
  with_db_lock db (fun () -> blob_ref_all db)

let blob_ref_all_classified db =
  with_db_lock db (fun () -> blob_ref_all_classified db)

let blob_ref_list_session db a1 =
  with_db_lock db (fun () -> blob_ref_list_session db a1)

let blob_ref_list_session_classified db a1 =
  with_db_lock db (fun () -> blob_ref_list_session_classified db a1)

let blob_ref_put db a1 =
  with_db_lock db (fun () -> blob_ref_put db a1)

let blob_ref_put_classified db a1 =
  with_db_lock db (fun () -> blob_ref_put_classified db a1)

let blob_ref_delete db a1 a2 a3 =
  with_db_lock db (fun () -> blob_ref_delete db a1 a2 a3)

let blob_ref_delete_classified db a1 a2 a3 =
  with_db_lock db (fun () -> blob_ref_delete_classified db a1 a2 a3)

let blob_ref_delete_session db a1 =
  with_db_lock db (fun () -> blob_ref_delete_session db a1)

let blob_ref_delete_session_classified db a1 =
  with_db_lock db (fun () -> blob_ref_delete_session_classified db a1)

let blob_ref_delete_hash db a1 =
  with_db_lock db (fun () -> blob_ref_delete_hash db a1)

let blob_ref_delete_hash_classified db a1 =
  with_db_lock db (fun () -> blob_ref_delete_hash_classified db a1)

let blob_v2_init db =
  with_db_lock db (fun () -> blob_v2_init db)

let blob_v2_all db =
  with_db_lock db (fun () -> blob_v2_all db)

let blob_v2_all_classified db =
  with_db_lock db (fun () -> blob_v2_all_classified db)

let blob_v2_get db a1 =
  with_db_lock db (fun () -> blob_v2_get db a1)

let blob_v2_get_classified db a1 =
  with_db_lock db (fun () -> blob_v2_get_classified db a1)

let blob_v2_list db =
  with_db_lock db (fun () -> blob_v2_list db)

let blob_v2_list_classified db =
  with_db_lock db (fun () -> blob_v2_list_classified db)

let blob_v2_insert db a1 =
  with_db_lock db (fun () -> blob_v2_insert db a1)

let blob_v2_insert_classified db a1 =
  with_db_lock db (fun () -> blob_v2_insert_classified db a1)

let blob_v2_put db a1 =
  with_db_lock db (fun () -> blob_v2_put db a1)

let blob_v2_put_classified db a1 =
  with_db_lock db (fun () -> blob_v2_put_classified db a1)

let blob_v2_update db a1 ~name ~metadata ~updated =
  with_db_lock db (fun () -> blob_v2_update db a1 ~name ~metadata ~updated)

let blob_v2_update_classified db a1 ~name ~metadata ~updated =
  with_db_lock db
    (fun () -> blob_v2_update_classified db a1 ~name ~metadata ~updated)

let blob_v2_delete db a1 =
  with_db_lock db (fun () -> blob_v2_delete db a1)

let blob_v2_delete_classified db a1 =
  with_db_lock db (fun () -> blob_v2_delete_classified db a1)

let blob_v2_hash_exists db a1 =
  with_db_lock db (fun () -> blob_v2_hash_exists db a1)

let blob_v2_hash_exists_classified db a1 =
  with_db_lock db (fun () -> blob_v2_hash_exists_classified db a1)

let blob_ref_v2_init db =
  with_db_lock db (fun () -> blob_ref_v2_init db)

let blob_ref_v2_all db =
  with_db_lock db (fun () -> blob_ref_v2_all db)

let blob_ref_v2_all_classified db =
  with_db_lock db (fun () -> blob_ref_v2_all_classified db)

let blob_ref_v2_list_session db a1 =
  with_db_lock db (fun () -> blob_ref_v2_list_session db a1)

let blob_ref_v2_list_session_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_list_session_classified db a1)

let blob_ref_v2_exists_blob db a1 =
  with_db_lock db (fun () -> blob_ref_v2_exists_blob db a1)

let blob_ref_v2_exists_blob_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_exists_blob_classified db a1)

let blob_ref_v2_put db a1 =
  with_db_lock db (fun () -> blob_ref_v2_put db a1)

let blob_ref_v2_put_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_put_classified db a1)

let blob_ref_v2_delete db a1 a2 a3 =
  with_db_lock db (fun () -> blob_ref_v2_delete db a1 a2 a3)

let blob_ref_v2_delete_classified db a1 a2 a3 =
  with_db_lock db (fun () -> blob_ref_v2_delete_classified db a1 a2 a3)

let blob_ref_v2_delete_session db a1 =
  with_db_lock db (fun () -> blob_ref_v2_delete_session db a1)

let blob_ref_v2_delete_session_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_delete_session_classified db a1)

let blob_ref_v2_delete_blob db a1 =
  with_db_lock db (fun () -> blob_ref_v2_delete_blob db a1)

let blob_ref_v2_delete_blob_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_delete_blob_classified db a1)

let codemode_repl_blob_init db =
  with_db_lock db (fun () -> codemode_repl_blob_init db)

let codemode_repl_blob_all db =
  with_db_lock db (fun () -> codemode_repl_blob_all db)

let codemode_repl_blob_all_classified db =
  with_db_lock db (fun () -> codemode_repl_blob_all_classified db)

let codemode_repl_blob_get db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_get db a1)

let codemode_repl_blob_get_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_get_classified db a1)

let codemode_repl_blob_list db =
  with_db_lock db (fun () -> codemode_repl_blob_list db)

let codemode_repl_blob_list_classified db =
  with_db_lock db (fun () -> codemode_repl_blob_list_classified db)

let codemode_repl_blob_put db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_put db a1)

let codemode_repl_blob_put_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_put_classified db a1)

let codemode_repl_blob_delete db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_delete db a1)

let codemode_repl_blob_delete_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_delete_classified db a1)

let codemode_repl_blob_ref_init db =
  with_db_lock db (fun () -> codemode_repl_blob_ref_init db)

let codemode_repl_blob_ref_all db =
  with_db_lock db (fun () -> codemode_repl_blob_ref_all db)

let codemode_repl_blob_ref_all_classified db =
  with_db_lock db (fun () -> codemode_repl_blob_ref_all_classified db)

let codemode_repl_blob_ref_list_session db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_list_session db a1)

let codemode_repl_blob_ref_list_session_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_list_session_classified db a1)

let codemode_repl_blob_ref_put db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_put db a1)

let codemode_repl_blob_ref_put_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_put_classified db a1)

let codemode_repl_blob_ref_delete_session db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_delete_session db a1)

let codemode_repl_blob_ref_delete_session_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_delete_session_classified db a1)

let codemode_repl_blob_ref_copy_session db ~source_id ~target_id =
  with_db_lock db (fun () -> codemode_repl_blob_ref_copy_session db ~source_id ~target_id)

let codemode_repl_blob_ref_copy_session_classified db ~source_id ~target_id =
  with_db_lock db (fun () -> codemode_repl_blob_ref_copy_session_classified db ~source_id ~target_id)

let codemode_repl_blob_delete_unreferenced db =
  with_db_lock db (fun () -> codemode_repl_blob_delete_unreferenced db)

let codemode_repl_blob_delete_unreferenced_classified db =
  with_db_lock db (fun () -> codemode_repl_blob_delete_unreferenced_classified db)

let codemode_repl_session_init db =
  with_db_lock db (fun () -> codemode_repl_session_init db)

let codemode_repl_session_all db =
  with_db_lock db (fun () -> codemode_repl_session_all db)

let codemode_repl_session_all_classified db =
  with_db_lock db (fun () -> codemode_repl_session_all_classified db)

let codemode_repl_session_get db a1 =
  with_db_lock db (fun () -> codemode_repl_session_get db a1)

let codemode_repl_session_get_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_session_get_classified db a1)

let codemode_repl_session_list db =
  with_db_lock db (fun () -> codemode_repl_session_list db)

let codemode_repl_session_list_classified db =
  with_db_lock db (fun () -> codemode_repl_session_list_classified db)

let codemode_repl_session_commit db a1 =
  with_db_lock db (fun () -> codemode_repl_session_commit db a1)

let codemode_repl_session_commit_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_session_commit_classified db a1)

let codemode_repl_session_put db a1 =
  with_db_lock db (fun () -> codemode_repl_session_put db a1)

let codemode_repl_session_put_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_session_put_classified db a1)

let codemode_repl_session_delete db a1 =
  with_db_lock db (fun () -> codemode_repl_session_delete db a1)

let codemode_repl_session_delete_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_session_delete_classified db a1)

let session_part_init db =
  with_db_lock db (fun () -> session_part_init db)

let session_part_all db =
  with_db_lock db (fun () -> session_part_all db)

let session_part_all_classified db =
  with_db_lock db (fun () -> session_part_all_classified db)

let session_part_count db =
  with_db_lock db (fun () -> session_part_count db)

let session_part_count_classified db =
  with_db_lock db (fun () -> session_part_count_classified db)

let session_part_get db a1 a2 =
  with_db_lock db (fun () -> session_part_get db a1 a2)

let session_part_get_classified db a1 a2 =
  with_db_lock db (fun () -> session_part_get_classified db a1 a2)

let session_part_list_message db a1 =
  with_db_lock db (fun () -> session_part_list_message db a1)

let session_part_list_message_classified db a1 =
  with_db_lock db (fun () -> session_part_list_message_classified db a1)

let session_part_list_session db a1 =
  with_db_lock db (fun () -> session_part_list_session db a1)

let session_part_list_session_classified db a1 =
  with_db_lock db (fun () -> session_part_list_session_classified db a1)

let session_part_list db =
  with_db_lock db (fun () -> session_part_list db)

let session_part_list_classified db =
  with_db_lock db (fun () -> session_part_list_classified db)

let session_part_insert db a1 =
  with_db_lock db (fun () -> session_part_insert db a1)

let session_part_insert_classified db a1 =
  with_db_lock db (fun () -> session_part_insert_classified db a1)

let session_part_insert_unchecked db a1 =
  with_db_lock db (fun () -> session_part_insert_unchecked db a1)

let session_part_insert_unchecked_classified db a1 =
  with_db_lock db (fun () -> session_part_insert_unchecked_classified db a1)

let session_part_put db a1 =
  with_db_lock db (fun () -> session_part_put db a1)

let session_part_put_classified db a1 =
  with_db_lock db (fun () -> session_part_put_classified db a1)

let session_part_delete db a1 a2 =
  with_db_lock db (fun () -> session_part_delete db a1 a2)

let session_part_delete_classified db a1 a2 =
  with_db_lock db (fun () -> session_part_delete_classified db a1 a2)

let session_part_delete_message db a1 =
  with_db_lock db (fun () -> session_part_delete_message db a1)

let session_part_delete_message_classified db a1 =
  with_db_lock db (fun () -> session_part_delete_message_classified db a1)

let session_part_delete_session db a1 =
  with_db_lock db (fun () -> session_part_delete_session db a1)

let session_part_delete_session_classified db a1 =
  with_db_lock db (fun () -> session_part_delete_session_classified db a1)

let session_part_replace_message db ~message_id a2 =
  with_db_lock db (fun () -> session_part_replace_message db ~message_id a2)

let session_part_replace_message_classified db ~message_id a2 =
  with_db_lock db
    (fun () -> session_part_replace_message_classified db ~message_id a2)

let credential_init db =
  with_db_lock db (fun () -> credential_init db)

let credential_all db =
  with_db_lock db (fun () -> credential_all db)

let credential_all_classified db =
  with_db_lock db (fun () -> credential_all_classified db)

let credential_get db a1 =
  with_db_lock db (fun () -> credential_get db a1)

let credential_get_classified db a1 =
  with_db_lock db (fun () -> credential_get_classified db a1)

let credential_list_integration db a1 =
  with_db_lock db (fun () -> credential_list_integration db a1)

let credential_list_integration_classified db a1 =
  with_db_lock db (fun () -> credential_list_integration_classified db a1)

let credential_put db a1 =
  with_db_lock db (fun () -> credential_put db a1)

let credential_put_classified db a1 =
  with_db_lock db (fun () -> credential_put_classified db a1)

let credential_delete db a1 =
  with_db_lock db (fun () -> credential_delete db a1)

let credential_delete_classified db a1 =
  with_db_lock db (fun () -> credential_delete_classified db a1)

let env_secret_init db =
  with_db_lock db (fun () -> env_secret_init db)

let env_secret_all db =
  with_db_lock db (fun () -> env_secret_all db)

let env_secret_all_classified db =
  with_db_lock db (fun () -> env_secret_all_classified db)

let env_secret_get_key db a1 a2 =
  with_db_lock db (fun () -> env_secret_get_key db a1 a2)

let env_secret_get_key_classified db a1 a2 =
  with_db_lock db (fun () -> env_secret_get_key_classified db a1 a2)

let env_secret_put db a1 =
  with_db_lock db (fun () -> env_secret_put db a1)

let env_secret_put_classified db a1 =
  with_db_lock db (fun () -> env_secret_put_classified db a1)

let env_secret_delete db a1 a2 =
  with_db_lock db (fun () -> env_secret_delete db a1 a2)

let env_secret_delete_classified db a1 a2 =
  with_db_lock db (fun () -> env_secret_delete_classified db a1 a2)

let env_secret_delete_project db a1 =
  with_db_lock db (fun () -> env_secret_delete_project db a1)

let env_secret_delete_project_classified db a1 =
  with_db_lock db (fun () -> env_secret_delete_project_classified db a1)

let fk_project db a1 a2 =
  with_db_lock db (fun () -> fk_project db a1 a2)

let fk_session db a1 a2 =
  with_db_lock db (fun () -> fk_session db a1 a2)

let fk_message db a1 a2 =
  with_db_lock db (fun () -> fk_message db a1 a2)

let fk_blob db a1 a2 =
  with_db_lock db (fun () -> fk_blob db a1 a2)

let fk_blob_v2 db a1 a2 =
  with_db_lock db (fun () -> fk_blob_v2 db a1 a2)

let fk_event_sequence db a1 =
  with_db_lock db (fun () -> fk_event_sequence db a1)

let fk_account db a1 =
  with_db_lock db (fun () -> fk_account db a1)


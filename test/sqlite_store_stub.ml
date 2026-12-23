(* Standalone stub of Sqlite_store for test_duck_kv.ml only.

   The full library needs OCaml 4.14 (effect identifier) and notty,
   so the duck kv wiring test compiles lib/json.ml, lib/duck_db.ml,
   this stub (as Sqlite_store), lib/kv.ml and the test directly:

     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml \
       lib/duck_db.ml .tmp-build/sqlite_store.ml \
       lib/duck_backend.ml lib/kv.ml \
       test/test_duck_kv.ml -o .tmp-build/test_duck_kv

   The stub keeps the kv table in a hashtable and decodes the
   CAST(x'hex' AS TEXT) literals Kv emits, enough for get/set/
   remove/lease on the default (sqlite) path.  Scan queries return
   no rows; scan is exercised on the duck path. *)

type error =
  | Sqlite_error of string
  | Not_found of string
  | Decode_error of string
  | Invalid of string

let error_to_string = function
  | Sqlite_error m | Not_found m | Decode_error m | Invalid m -> m

type perm_row = string * string * string * string * int64 * int64

type t = {
  path : string;
  table : (string, string) Hashtbl.t;
  machine : (string, string option) Hashtbl.t;
  mutable account_state : (string option * string option) option;
  mutable permission : perm_row list;
  project : (string, string option list) Hashtbl.t;
  workspace : (string, string option list) Hashtbl.t;
  (* phase 11: full column lists keyed by PK tuple *)
  project_directory : (string * string, string option list) Hashtbl.t;
  worktree : (string * string, string option list) Hashtbl.t;
  space : (string * string, string option list) Hashtbl.t;
  (* phase 12: full column lists keyed by PK *)
  instruction_entry : (string * string, string option list) Hashtbl.t;
  instruction_state : (string, string option list) Hashtbl.t;
  session_inbox : (string, string option list) Hashtbl.t;
  (* phase 13 *)
  instruction_blob : (string, string option) Hashtbl.t;
  job : (string, string option list) Hashtbl.t;
  (* phase 14: full column lists keyed by PK *)
  account : (string, string option list) Hashtbl.t;
  control_account : (string * string, string option list) Hashtbl.t;
  event : (string, string option list) Hashtbl.t;
  session_asset : (string, string option list) Hashtbl.t;
  (* phase 15: full column lists keyed by PK *)
  artifact : (string, string option list) Hashtbl.t;
  automation : (string, string option list) Hashtbl.t;
  blob : (string, string option list) Hashtbl.t;
  blob_ref : (string * string * string, string option list) Hashtbl.t;
  blob_v2 : (string, string option list) Hashtbl.t;
  blob_ref_v2 :
    (string * string * string, string option list) Hashtbl.t;
  (* phase 16 *)
  codemode_repl_blob : (string, string option list) Hashtbl.t;
  codemode_repl_blob_ref :
    (string * string, string option list) Hashtbl.t;
  codemode_repl_session : (string, string option list) Hashtbl.t;
  (* phase 17: keyed by (message_id, ordinal) *)
  session_part : (string * int, string option list) Hashtbl.t;
  (* phase 19: keyed by (scope_key, name) *)
  env_secret : (string * string, string option list) Hashtbl.t;
  event_seq : (string, int * string option) Hashtbl.t;
  mutable calls : int;
  duck_token : unit ref;
}

let make path =
  {
    path;
    table = Hashtbl.create 16;
    machine = Hashtbl.create 16;
    account_state = None;
    permission = [];
    project = Hashtbl.create 16;
    workspace = Hashtbl.create 16;
    project_directory = Hashtbl.create 16;
    worktree = Hashtbl.create 16;
    space = Hashtbl.create 16;
    instruction_entry = Hashtbl.create 16;
    instruction_state = Hashtbl.create 16;
    session_inbox = Hashtbl.create 16;
    instruction_blob = Hashtbl.create 16;
    job = Hashtbl.create 16;
    account = Hashtbl.create 16;
    control_account = Hashtbl.create 16;
    event = Hashtbl.create 16;
    session_asset = Hashtbl.create 16;
    artifact = Hashtbl.create 16;
    automation = Hashtbl.create 16;
    blob = Hashtbl.create 16;
    blob_ref = Hashtbl.create 16;
    blob_v2 = Hashtbl.create 16;
    blob_ref_v2 = Hashtbl.create 16;
    codemode_repl_blob = Hashtbl.create 16;
    codemode_repl_blob_ref = Hashtbl.create 16;
    codemode_repl_session = Hashtbl.create 16;
    session_part = Hashtbl.create 16;
    env_secret = Hashtbl.create 16;
    event_seq = Hashtbl.create 16;
    calls = 0;
    duck_token = ref ();
  }

let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"

let sql_text_opt = function None -> "NULL" | Some s -> sql_text s

let sql_int = string_of_int
let sql_int64 = Int64.to_string

let now_counter = ref 1_700_000_000_000L

let now_ms () =
  now_counter := Int64.add !now_counter 1L;
  !now_counter

(* all CAST(x'..' AS TEXT) literals in order, hex-decoded *)
let literals script =
  let marker = "CAST(x'" in
  let mlen = String.length marker in
  let n = String.length script in
  let rec find i =
    if i + mlen > n then None
    else if String.sub script i mlen = marker then Some i
    else find (i + 1)
  in
  let rec loop i acc =
    match find i with
    | None -> List.rev acc
    | Some start ->
        let hex_start = start + mlen in
        let rec hex_end j =
          if j >= n || script.[j] = '\'' then j else hex_end (j + 1)
        in
        let stop = hex_end hex_start in
        let hex = String.sub script hex_start (stop - hex_start) in
        let bytes =
          String.init (String.length hex / 2) (fun k ->
              Char.chr
                (int_of_string ("0x" ^ String.sub hex (k * 2) 2)))
        in
        loop stop (bytes :: acc)
  in
  loop 0 []

let contains_sub s sub =
  let n = String.length s and m = String.length sub in
  let rec go i = i + m <= n && (String.sub s i m = sub || go (i + 1)) in
  go 0

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let lease_owner raw =
  match Json.parse raw with
  | Ok (Json.Object fields) -> (
      match List.assoc_opt "owner" fields with
      | Some (Json.String owner) -> Some owner
      | _ -> None)
  | _ -> None

(* phase 10: project/workspace stub rows are full column lists
   of string options, projected by column name on query. *)
let project_columns =
  [ "id"; "worktree"; "vcs"; "name"; "icon_url";
    "icon_url_override"; "icon_color"; "time_created";
    "time_updated"; "time_initialized"; "time_active";
    "time_archived"; "sandboxes"; "commands" ]

let workspace_columns =
  [ "id"; "provider"; "binding"; "created_at"; "last_used_at" ]

let project_row id worktree =
  [ Some id; Some worktree; None; None; None; None; None;
    Some "1000"; Some "1000"; None; Some "0"; None; Some "[]"; None ]

let set_col row columns name value =
  List.map2 (fun c v -> if c = name then value else v) columns row

let project_cols row columns =
  List.map
    (fun c ->
      let rec find i = function
        | [] -> None
        | x :: _ when x = c -> List.nth_opt row i |> Option.join
        | _ :: t -> find (i + 1) t
      in
      find 0 project_columns)
    columns

let workspace_cols row columns =
  List.map
    (fun c ->
      let rec find i = function
        | [] -> None
        | x :: _ when x = c -> List.nth_opt row i |> Option.join
        | _ :: t -> find (i + 1) t
      in
      find 0 workspace_columns)
    columns

(* bare integers outside CAST(x'..' AS TEXT) literals *)
let bare_ints script =
  let buf = Buffer.create (String.length script) in
  let rec strip i =
    if i >= String.length script then ()
    else if
      i + 7 <= String.length script
      && String.sub script i 7 = "CAST(x'"
    then
      let rec close j =
        if j >= String.length script || script.[j] = '\'' then j
        else close (j + 1)
      in
      strip (close (i + 7) + 1)
    else begin
      Buffer.add_char buf script.[i];
      strip (i + 1)
    end
  in
  strip 0;
  let text = Buffer.contents buf in
  let rec scan i cur acc =
    if i >= String.length text then
      List.rev (match cur with Some v -> v :: acc | None -> acc)
    else
      let c = text.[i] in
      if c >= '0' && c <= '9' then scan (i + 1) (Some (Option.value cur ~default:"" ^ String.make 1 c)) acc
      else scan (i + 1) None (match cur with Some v -> v :: acc | None -> acc)
  in
  scan 0 None []


let project_directory_columns =
  [ "project_id"; "directory"; "type"; "strategy"; "time_created" ]

let worktree_columns =
  [ "project_id"; "directory"; "strategy"; "time_created" ]

let space_columns = [ "space"; "key"; "value"; "revision" ]

let instruction_entry_columns =
  [ "session_id"; "key"; "value"; "removed"; "time_created";
    "time_updated" ]

let instruction_state_columns =
  [ "session_id"; "epoch_start"; "through_seq"; "initial_values";
    "current_values" ]

let session_inbox_columns =
  [ "id"; "session_id"; "type"; "payload"; "delivery";
    "enqueued_seq"; "time_created"; "wake_on_restart" ]

let job_columns =
  [ "notification_id"; "id"; "session_id"; "child_session_id";
    "kind"; "title"; "status"; "output"; "error"; "recovery";
    "time_created"; "time_updated" ]

let account_columns =
  [ "id"; "email"; "url"; "access_token"; "refresh_token";
    "token_expiry"; "time_created"; "time_updated" ]

let control_account_columns =
  [ "email"; "url"; "access_token"; "refresh_token";
    "token_expiry"; "active"; "time_created"; "time_updated" ]

let event_columns =
  [ "id"; "aggregate_id"; "seq"; "created"; "type"; "data" ]

let session_asset_columns =
  [ "id"; "session_id"; "message_id"; "seq"; "position";
    "call_id"; "source"; "type"; "mime"; "name"; "key"; "blob_id";
    "path"; "environment_id"; "bytes"; "width"; "height";
    "duration_ms"; "text"; "time_created"; "time_updated" ]

let artifact_columns =
  [ "id"; "project_id"; "session_id"; "directory"; "provider";
    "title"; "entry"; "url"; "visibility"; "destination";
    "manifest"; "receipt"; "time_created"; "time_updated" ]

let automation_columns =
  [ "id"; "project_id"; "session_id"; "directory"; "name";
    "trigger"; "tz"; "action"; "status"; "next_due_at";
    "expires_at"; "run_count"; "failures"; "last_run_at";
    "last_message_id"; "last_outcome"; "last_output"; "timeout";
    "retry_at"; "state"; "event_position"; "time_created";
    "time_updated" ]

let blob_columns =
  [ "hash"; "mime"; "bytes"; "width"; "height"; "data";
    "time_created" ]

let blob_ref_columns =
  [ "session_id"; "message_id"; "hash"; "seq" ]

let blob_v2_columns =
  [ "id"; "session_id"; "hash"; "mime"; "bytes"; "name"; "width";
    "height"; "duration_ms"; "metadata"; "time_created";
    "time_updated" ]

let blob_ref_v2_columns =
  [ "session_id"; "message_id"; "blob_id"; "seq" ]

let codemode_repl_blob_columns = [ "hash"; "bytes"; "data" ]
let codemode_repl_blob_ref_columns = [ "session_id"; "hash" ]

let codemode_repl_session_columns =
  [ "session_id"; "visible_seq"; "root_blob"; "bytes"; "metadata";
    "time_updated" ]

let env_secret_columns =
  [ "id"; "name"; "scope"; "scope_key"; "project_id"; "value";
    "time_created"; "time_updated" ]

let session_part_columns =
  [ "message_id"; "session_id"; "ordinal"; "type"; "call_id";
    "time_created"; "time_updated"; "data" ]

let cols_of all_columns row columns =
  List.map
    (fun c ->
      let rec find i = function
        | [] -> None
        | x :: _ when x = c -> List.nth_opt row i |> Option.join
        | _ :: t -> find (i + 1) t
      in
      find 0 all_columns)
    columns

(* encoded RETURNING helpers, same shape as sqlite_store *)
let encoded_column expr =
  "(CASE WHEN (" ^ expr ^ ") IS NULL THEN 'N' ELSE 'V' || hex(CAST(("
  ^ expr ^ ") AS TEXT)) END)"

let is_encoded_row line =
  line <> ""
  && List.for_all
       (fun field ->
         field = "N"
         || (String.length field > 0 && field.[0] = 'V'))
       (String.split_on_char '|' line)

let decode_row line =
  String.split_on_char '|' line
  |> List.map (fun field ->
         if field = "N" then None
         else
           let hex = String.sub field 1 (String.length field - 1) in
           Some
             (String.init (String.length hex / 2) (fun k ->
                  Char.chr
                    (int_of_string
                       ("0x" ^ String.sub hex (k * 2) 2)))))

(* VALUES (...) tokens of one INSERT statement: NULL -> None,
   CAST(x'..' AS TEXT) -> decoded, bare integer -> its text.
   Commas inside CAST(...) parens do not split. *)
let values_of script =
  let marker = "VALUES (" in
  let mlen = String.length marker in
  let n = String.length script in
  let rec find i =
    if i + mlen > n then None
    else if String.sub script i mlen = marker then Some (i + mlen)
    else find (i + 1)
  in
  match find 0 with
  | None -> []
  | Some start ->
      let rec split i depth cur acc =
        if i >= n then List.rev (cur :: acc)
        else
          match script.[i] with
          | '(' -> split (i + 1) (depth + 1) (cur ^ "(") acc
          | ')' when depth = 0 -> List.rev (cur :: acc)
          | ')' -> split (i + 1) (depth - 1) (cur ^ ")") acc
          | ',' when depth = 0 -> split (i + 1) depth "" (cur :: acc)
          | c -> split (i + 1) depth (cur ^ String.make 1 c) acc
      in
      split start 0 "" []
      |> List.map (fun token ->
             let token = String.trim token in
             if token = "NULL" then None
             else
               match literals token with
               | [ v ] -> Some v
               | _ -> Some token)

let int_of_opt = function
  | Some s -> Option.value (Int64.of_string_opt s) ~default:0L
  | None -> 0L

let exec store script =
  store.calls <- store.calls + 1;
  match literals script with
  | key :: value :: rest when starts_with "INSERT INTO kv" script ->
      (* lease claim carries the owner as third literal and a
         RETURNING clause; plain set has neither *)
      if String.length script > 0 && rest <> [] then
        let owner = List.hd rest in
        let allowed =
          match Hashtbl.find_opt store.table key with
          | None -> true
          | Some raw -> lease_owner raw = Some owner
        in
        if allowed then begin
          Hashtbl.replace store.table key value;
          Ok [ key ]
        end
        else Ok []
      else begin
        Hashtbl.replace store.table key value;
        Ok []
      end
  | key :: rest when starts_with "DELETE FROM kv" script ->
      (match rest with
       | owner :: _ ->
           (match Hashtbl.find_opt store.table key with
            | Some raw when lease_owner raw = Some owner ->
                Hashtbl.remove store.table key
            | _ -> ())
       | [] -> Hashtbl.remove store.table key);
      Ok []
  | _ when starts_with "INSERT INTO account_state" script ->
      let lits = literals script in
      let get i = List.nth_opt lits i in
      (* NULL literals emit no CAST; positions shift, so the stub
         only models both-present and both-NULL shapes *)
      store.account_state <-
        Some
          (match lits with
           | [ a; o ] -> (Some a, Some o)
           | [ a ] -> (Some a, None)
           | _ -> (None, None));
      ignore get;
      Ok []
  | _ when starts_with "DELETE FROM account_state" script ->
      store.account_state <- None;
      Ok []
  | name :: _ when starts_with "INSERT INTO machine" script ->
      if not (Hashtbl.mem store.machine name) then
        Hashtbl.replace store.machine name None;
      Ok []
  | key :: name :: _ when starts_with "UPDATE machine" script ->
      if Hashtbl.mem store.machine name then
        Hashtbl.replace store.machine name (Some key);
      Ok []
  | name :: _ when starts_with "DELETE FROM machine" script ->
      Hashtbl.remove store.machine name;
      Ok []
  | id :: project :: action :: resource :: _
    when starts_with "INSERT OR IGNORE INTO permission" script ->
      if not (List.exists (fun (k, _, _, _, _, _) -> k = id) store.permission)
      then
        store.permission <-
          store.permission @ [ (id, project, action, resource, 1L, 1L) ];
      Ok []
  | action :: resource :: id :: _
    when starts_with "UPDATE permission" script ->
      store.permission <-
        List.map
          (fun (k, pr, a, r, c, u) ->
            if k = id then (k, pr, action, resource, c, Int64.succ u)
            else (k, pr, a, r, c, u))
          store.permission;
      Ok []
  | id :: _ when starts_with "DELETE FROM permission" script ->
      store.permission <-
        List.filter (fun (k, _, _, _, _, _) -> k <> id) store.permission;
      Ok []
  | agg :: owner :: _
    when starts_with "INSERT INTO event_sequence" script
         && String.length script > 0
         && contains_sub script "RETURNING" -> (
      match Hashtbl.find_opt store.event_seq agg with
      | None ->
          Hashtbl.replace store.event_seq agg (-1, Some owner);
          Ok [ agg ]
      | Some (seq, None) ->
          Hashtbl.replace store.event_seq agg (seq, Some owner);
          Ok [ agg ]
      | Some (_, Some current) when current = owner -> Ok [ agg ]
      | Some _ -> Ok [])
  | agg :: owner :: _
    when starts_with "UPDATE event_sequence" script -> (
      match Hashtbl.find_opt store.event_seq agg with
      | Some (seq, Some current) when current = owner ->
          Hashtbl.replace store.event_seq agg (seq, None);
          Ok [ agg ]
      | _ -> Ok [])
  | agg :: _ when starts_with "INSERT INTO event_sequence" script ->
      (* upsert set/raise: seq digits are the only bare integer *)
      let seq =
        (* last bare integer in the script is the seq value *)
        let n = String.length script in
        let rec scan i cur acc =
          if i >= n then (match cur with Some v -> v :: acc | None -> acc)
          else
            let c = script.[i] in
            if c >= '0' && c <= '9' then
              scan (i + 1)
                (Some ((Option.value cur ~default:0 * 10) + Char.code c - 48))
                acc
            else
              scan (i + 1) None
                (match cur with Some v -> v :: acc | None -> acc)
        in
        match scan 0 None [] with v :: _ -> v | [] -> 0
      in
      let only_raise = contains_sub script "max(" in
      let seq' =
        match Hashtbl.find_opt store.event_seq agg with
        | Some (cur, _) when only_raise -> max cur seq
        | _ -> seq
      in
      Hashtbl.replace store.event_seq agg (seq', None);
      Ok []

  | _ when starts_with "INSERT INTO project_directory" script ->
      (match values_of script with
       | [ Some project; Some directory; type_; strategy; created ] -> (
           match
             Hashtbl.find_opt store.project_directory
               (project, directory)
           with
           | Some old ->
               Hashtbl.replace store.project_directory
                 (project, directory)
                 [ Some project; Some directory; type_; strategy;
                   List.nth old 4 ]
           | None ->
               Hashtbl.replace store.project_directory
                 (project, directory)
                 [ Some project; Some directory; type_; strategy;
                   created ])
       | _ -> ());
      Ok []
  | _ when starts_with "INSERT OR IGNORE INTO project_directory" script ->
      (match values_of script with
       | [ Some project; Some directory; _; _; _ ] as row ->
           if
             not
               (Hashtbl.mem store.project_directory
                  (project, directory))
           then
             Hashtbl.replace store.project_directory
               (project, directory) row
       | _ -> ());
      Ok []
  | _ when starts_with "DELETE FROM project_directory" script -> (
      match literals script with
      | project :: directory :: _ ->
          if Hashtbl.mem store.project_directory (project, directory)
          then begin
            Hashtbl.remove store.project_directory
              (project, directory);
            Ok [ "V" ^ hex_encode directory ]
          end
          else Ok []
      | _ -> Ok [])
  | _ when starts_with "INSERT OR IGNORE INTO project (id, worktree, vcs, name" script ->
      (* full-row import; stub models the all-present shape *)
      (match literals script with
       | id :: worktree :: vcs :: name :: icon :: icon_o :: color
         :: created :: updated :: initialized :: active :: sandboxes
         :: commands :: _ ->
           if not (Hashtbl.mem store.project id) then
             Hashtbl.replace store.project id
               [ Some id; Some worktree; Some vcs; Some name;
                 Some icon; Some icon_o; Some color; Some created;
                 Some updated; Some initialized; Some active; None;
                 Some sandboxes; Some commands ]
       | _ -> ());
      Ok []
  | _ when starts_with "INSERT OR IGNORE INTO project" script ->
      (match literals script with
       | id :: worktree :: _ ->
           if not (Hashtbl.mem store.project id) then
             Hashtbl.replace store.project id
               (project_row id worktree)
       | _ -> ());
      Ok []
  | _ when starts_with "INSERT INTO project" script ->
      (match literals script with
       | id :: worktree :: rest ->
           if not (Hashtbl.mem store.project id) then
             Hashtbl.replace store.project id
               (set_col (project_row id worktree) project_columns
                  "vcs" (List.nth_opt rest 0))
       | _ -> ());
      Ok []
  | _ when starts_with "DELETE FROM project" script ->
      (match literals script with
       | id :: _ -> Hashtbl.remove store.project id
       | [] -> ());
      Ok []
  | _ when starts_with "INSERT INTO workspace" script ->
      (match (literals script, bare_ints script) with
       | id :: provider :: rest, created :: last :: _ ->
           let binding = List.nth_opt rest 0 in
           (match Hashtbl.find_opt store.workspace id with
            | Some old ->
                Hashtbl.replace store.workspace id
                  [ Some id; Some provider; binding;
                    List.nth old 3; Some last ]
            | None ->
                Hashtbl.replace store.workspace id
                  [ Some id; Some provider; binding; Some created;
                    Some last ])
       | _ -> ());
      Ok []
  | _ when starts_with "UPDATE workspace" script ->
      (match (literals script, bare_ints script) with
       | id :: _, now :: _ -> (
           match Hashtbl.find_opt store.workspace id with
           | Some old ->
               Hashtbl.replace store.workspace id
                 (set_col old workspace_columns "last_used_at"
                    (Some now))
           | None -> ())
       | _ -> ());
      Ok []
  | _ when starts_with "DELETE FROM workspace" script ->
      (match literals script with
       | id :: _ -> Hashtbl.remove store.workspace id
       | [] -> ());
      Ok []
  | _ when starts_with "INSERT INTO instruction_entry" script -> (
      match values_of script with
      | [ Some sid; Some key; value; removed; _created; updated ] -> (
          match Hashtbl.find_opt store.instruction_entry (sid, key) with
          | Some old ->
              Hashtbl.replace store.instruction_entry (sid, key)
                [ Some sid; Some key; value; removed; List.nth old 4;
                  updated ]
          | None ->
              Hashtbl.replace store.instruction_entry (sid, key)
                [ Some sid; Some key; value; removed; _created;
                  updated ])
      | _ -> ());
      Ok []
  | _ when starts_with "INSERT OR IGNORE INTO instruction_entry" script ->
      (* fork copy SELECT: literals child, parent; bare ints now, now *)
      (match (literals script, bare_ints script) with
       | child :: parent :: _, created :: updated :: _ ->
           Hashtbl.fold
             (fun (sid, key) row acc ->
               if sid = parent then (key, row) :: acc else acc)
             store.instruction_entry []
           |> List.iter (fun (key, row) ->
                  if
                    not
                      (Hashtbl.mem store.instruction_entry (child, key))
                  then
                    Hashtbl.replace store.instruction_entry (child, key)
                      [ Some child; Some key; List.nth row 2;
                        List.nth row 3; Some created; Some updated ])
       | _ -> ());
      Ok []
  | _ when starts_with "INSERT INTO instruction_state" script -> (
      match values_of script with
      | [ Some sid; epoch; through; initial; current ] -> (
          match Hashtbl.find_opt store.instruction_state sid with
          | Some old ->
              Hashtbl.replace store.instruction_state sid
                [ Some sid; List.nth old 1; List.nth old 2;
                  List.nth old 3; current ]
          | None ->
              Hashtbl.replace store.instruction_state sid
                [ Some sid; epoch; through; initial; current ])
      | _ -> ());
      Ok []
  | _ when starts_with "INSERT OR IGNORE INTO instruction_state" script -> (
      match values_of script with
      | [ Some sid; _; _; _; _ ] as row ->
          if not (Hashtbl.mem store.instruction_state sid) then
            Hashtbl.replace store.instruction_state sid row
      | _ -> ());
      Ok []
  | _ when starts_with "UPDATE instruction_state" script -> (
      match (literals script, bare_ints script) with
      | sid :: _, epoch :: _ -> (
          match Hashtbl.find_opt store.instruction_state sid with
          | Some old ->
              Hashtbl.replace store.instruction_state sid
                [ Some sid; Some epoch; Some epoch; List.nth old 4;
                  List.nth old 4 ]
          | None -> ())
      | _ -> ());
      Ok []
  | _ when starts_with "INSERT OR IGNORE INTO session_inbox" script -> (
      match values_of script with
      | [ Some id; Some sid; type_; payload; delivery; wake; seq;
          created ] ->
          let conflict =
            Hashtbl.mem store.session_inbox id
            || Hashtbl.fold
                 (fun _ row acc ->
                   acc
                   || (List.nth row 1 = Some sid
                      && List.nth row 5 = seq))
                 store.session_inbox false
          in
          if not conflict then
            Hashtbl.replace store.session_inbox id
              [ Some id; Some sid; type_; payload; delivery; seq;
                created; wake ]
      | _ -> ());
      Ok []
  | _ when starts_with "DELETE FROM session_inbox" script -> (
      match literals script with
      | id :: _ -> Hashtbl.remove store.session_inbox id
      | [] -> ());
      Ok []
  | _ when starts_with "UPDATE session_inbox SET delivery" script -> (
      match literals script with
      | delivery :: id :: _ -> (
          match Hashtbl.find_opt store.session_inbox id with
          | Some old ->
              Hashtbl.replace store.session_inbox id
                (set_col old session_inbox_columns "delivery"
                   (Some delivery))
          | None -> ())
      | _ -> ());
      Ok []
  | _ when starts_with "UPDATE session_inbox SET wake_on_restart" script -> (
      match literals script with
      | id :: sid :: _ -> (
          match Hashtbl.find_opt store.session_inbox id with
          | Some old
            when List.nth old 1 = Some sid
                 && List.nth old 2 = Some "synthetic" ->
              Hashtbl.replace store.session_inbox id
                (set_col old session_inbox_columns "wake_on_restart"
                   (Some "1"))
          | _ -> ())
      | _ -> ());
      Ok []
  | _ when starts_with "INSERT OR REPLACE INTO instruction_blob" script -> (
      match values_of script with
      | [ Some hash; value ] ->
          Hashtbl.replace store.instruction_blob hash value
      | _ -> ());
      Ok []
  | _ when starts_with "INSERT INTO job" script -> (
      (* plain INSERT errors on duplicate PK; ON CONFLICT upsert
         updates every column except PK and time_created *)
      match values_of script with
      | [ Some nid; _; _; _; _; _; _; _; _; _; _; _ ] as row -> (
          match Hashtbl.find_opt store.job nid with
          | Some old when contains_sub script "ON CONFLICT" ->
              Hashtbl.replace store.job nid
                (List.mapi
                   (fun i v -> if i = 10 then List.nth old 10 else v)
                   row);
              Ok []
          | Some _ ->
              Error
                (Sqlite_error
                   "UNIQUE constraint failed: job.notification_id")
          | None ->
              Hashtbl.replace store.job nid row;
              Ok [])
      | _ -> Ok [])
  | _ when starts_with "UPDATE job SET" script -> (
      (* assignments carry no commas inside CAST(x'hex' AS TEXT) *)
      (* value after [name =] in [token], cut at WHERE *)
      let rhs name token =
        let marker = name ^ " =" in
        let mlen = String.length marker in
        let rec find i =
          if i + mlen > String.length token then None
          else if String.sub token i mlen = marker then Some (i + mlen)
          else find (i + 1)
        in
        match find 0 with
        | None -> None
        | Some start ->
            let rest =
              String.sub token start (String.length token - start)
            in
            let rest =
              match
                let rec w i =
                  if i + 7 > String.length rest then None
                  else if String.sub rest i 7 = " WHERE " then Some i
                  else w (i + 1)
                in
                w 0
              with
              | Some i -> String.sub rest 0 i
              | None -> rest
            in
            let v = String.trim rest in
            if v = "NULL" then None
            else
              match literals v with
              | [ x ] -> Some x
              | _ -> Some v
      in
      let tokens = String.split_on_char ',' script in
      let find name =
        List.find_opt (fun t -> contains_sub t (name ^ " =")) tokens
      in
      (match find "notification_id" with
       | Some where_token -> (
           match rhs "notification_id" where_token with
           | Some nid -> (
               match Hashtbl.find_opt store.job nid with
               | Some old ->
                   let set name col row =
                     match find name with
                     | Some token -> set_col row job_columns col (rhs name token)
                     | None -> row
                   in
                   Hashtbl.replace store.job nid
                     (old |> set "status" "status"
                      |> set "output" "output" |> set "error" "error"
                      |> set "time_updated" "time_updated")
               | None -> ())
           | None -> ())
       | None -> ());
      Ok [])
  | _ when starts_with "DELETE FROM job" script -> (
      match literals script with
      | nid :: _ -> Hashtbl.remove store.job nid
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT INTO account" script -> (
      match values_of script with
      | [ Some id; _; _; _; _; _; _; _ ] as row -> (
          match Hashtbl.find_opt store.account id with
          | Some old when contains_sub script "ON CONFLICT" ->
              Hashtbl.replace store.account id
                (List.mapi
                   (fun i v -> if i = 6 then List.nth old 6 else v)
                   row);
              Ok []
          | Some _ ->
              Error
                (Sqlite_error "UNIQUE constraint failed: account.id")
          | None ->
              Hashtbl.replace store.account id row;
              Ok [])
      | _ -> Ok [])
  | _ when starts_with "DELETE FROM account" script -> (
      match literals script with
      | id :: _ -> Hashtbl.remove store.account id
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT INTO control_account" script -> (
      match values_of script with
      | [ Some email; Some url; _; _; _; _; _; _ ] as row -> (
          match
            Hashtbl.find_opt store.control_account (email, url)
          with
          | Some old when contains_sub script "ON CONFLICT" ->
              Hashtbl.replace store.control_account (email, url)
                (List.mapi
                   (fun i v -> if i = 6 then List.nth old 6 else v)
                   row);
              Ok []
          | Some _ ->
              Error
                (Sqlite_error
                   "UNIQUE constraint failed: control_account")
          | None ->
              Hashtbl.replace store.control_account (email, url) row;
              Ok [])
      | _ -> Ok [])
  | _
    when starts_with "UPDATE control_account SET active = 0" script
    ->
      Hashtbl.filter_map_inplace
        (fun _ row ->
          Some
            (set_col row control_account_columns "active"
               (Some "0")))
        store.control_account;
      Ok []
  | _
    when starts_with "UPDATE control_account SET active = 1" script
    -> (
      match literals script with
      | email :: url :: _ -> (
          match
            Hashtbl.find_opt store.control_account (email, url)
          with
          | Some row ->
              Hashtbl.replace store.control_account (email, url)
                (set_col row control_account_columns "active"
                   (Some "1"))
          | None -> ())
      | _ -> ());
      Ok []
  | _ when starts_with "DELETE FROM control_account" script -> (
      match literals script with
      | email :: url :: _ ->
          Hashtbl.remove store.control_account (email, url)
      | _ -> ());
      Ok []
  | _ when starts_with "INSERT INTO event" script -> (
      match values_of script with
      | [ Some id; _; _; _; _; _ ] as row -> (
          if Hashtbl.mem store.event id then
            Error
              (Sqlite_error "UNIQUE constraint failed: event.id")
          else begin
            Hashtbl.replace store.event id row;
            Ok []
          end)
      | _ -> Ok [])
  | _ when starts_with "DELETE FROM event WHERE aggregate_id" script
    -> (
      match literals script with
      | agg :: _ ->
          let doomed =
            Hashtbl.fold
              (fun id row acc ->
                if List.nth row 1 = Some agg then id :: acc
                else acc)
              store.event []
          in
          List.iter (Hashtbl.remove store.event) doomed
      | [] -> ());
      Ok []
  | _ when starts_with "DELETE FROM event" script -> (
      match literals script with
      | id :: _ -> Hashtbl.remove store.event id
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT OR REPLACE INTO session_asset" script
    -> (
      match values_of script with
      | Some id :: _ as row
        when List.length row = 21 ->
          Hashtbl.replace store.session_asset id row
      | _ -> ());
      Ok []
  | _
    when starts_with "DELETE FROM session_asset WHERE session_id"
           script -> (
      match literals script with
      | sid :: _ ->
          let doomed =
            Hashtbl.fold
              (fun id row acc ->
                if List.nth row 1 = Some sid then id :: acc
                else acc)
              store.session_asset []
          in
          List.iter (Hashtbl.remove store.session_asset) doomed
      | [] -> ());
      Ok []
  | _
    when starts_with "DELETE FROM session_asset WHERE message_id"
           script -> (
      match literals script with
      | mid :: _ ->
          let doomed =
            Hashtbl.fold
              (fun id row acc ->
                if List.nth row 2 = Some mid then id :: acc
                else acc)
              store.session_asset []
          in
          List.iter (Hashtbl.remove store.session_asset) doomed
      | [] -> ());
      Ok []
  | _ when starts_with "DELETE FROM session_asset" script -> (
      match literals script with
      | id :: _ -> Hashtbl.remove store.session_asset id
      | [] -> ());
      Ok []

  | _ when starts_with "INSERT INTO codemode_repl_session" script -> (
      (* commit upsert (MAX visible_seq) or fork copy SELECT;
         values form carries literals, copy form names ids *)
      if contains_sub script "SELECT" then
        match literals script with
        | target :: source :: _ -> (
            match
              Hashtbl.find_opt store.codemode_repl_session source
            with
            | Some row ->
                Hashtbl.replace store.codemode_repl_session target
                  (Some target :: List.tl row);
                Ok []
            | None -> Ok [])
        | _ -> Ok []
      else
        match values_of script with
        | [ Some sid; seq; root; bytes; metadata; updated ] ->
            let seq =
              if contains_sub script "MAX(visible_seq" then
                match
                  Hashtbl.find_opt store.codemode_repl_session sid
                with
                | Some old
                  when int_of_opt (List.nth old 1)
                       > int_of_opt seq ->
                    List.nth old 1
                | _ -> seq
              else seq
            in
            Hashtbl.replace store.codemode_repl_session sid
              [ Some sid; seq; root; bytes; metadata; updated ];
            Ok []
        | _ -> Ok [])
  | _ when starts_with "DELETE FROM codemode_repl_session" script
    -> (
      match literals script with
      | sid :: _ -> Hashtbl.remove store.codemode_repl_session sid
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT OR IGNORE INTO codemode_repl_blob_ref" script
    -> (
      if contains_sub script "SELECT" then
        match literals script with
        | target :: source :: _ ->
            Hashtbl.fold
              (fun (s, h) _ acc ->
                if s = source then (target, h) :: acc else acc)
              store.codemode_repl_blob_ref []
            |> List.iter (fun ((t, h) as k) ->
                   if not (Hashtbl.mem store.codemode_repl_blob_ref k)
                   then
                     Hashtbl.replace store.codemode_repl_blob_ref k
                       [ Some t; Some h ]);
            Ok []
        | _ -> Ok []
      else
        match values_of script with
        | [ Some sid; Some hash ] as row ->
            if
              not
                (Hashtbl.mem store.codemode_repl_blob_ref
                   (sid, hash))
            then
              Hashtbl.replace store.codemode_repl_blob_ref
                (sid, hash) row;
            Ok []
        | _ -> Ok [])
  | _
    when starts_with "DELETE FROM codemode_repl_blob_ref" script
    -> (
      match literals script with
      | sid :: _ ->
          let doomed =
            Hashtbl.fold
              (fun ((s, _) as k) _ acc ->
                if s = sid then k :: acc else acc)
              store.codemode_repl_blob_ref []
          in
          List.iter
            (Hashtbl.remove store.codemode_repl_blob_ref)
            doomed
      | [] -> ());
      Ok []
  | _
    when starts_with "DELETE FROM codemode_repl_blob WHERE hash NOT IN"
           script ->
      let referenced =
        Hashtbl.fold
          (fun (_, h) _ acc -> h :: acc)
          store.codemode_repl_blob_ref []
      in
      let doomed =
        Hashtbl.fold
          (fun hash _ acc ->
            if List.mem hash referenced then acc else hash :: acc)
          store.codemode_repl_blob []
      in
      List.iter (Hashtbl.remove store.codemode_repl_blob) doomed;
      Ok []
  | _
    when starts_with "INSERT OR REPLACE INTO codemode_repl_blob"
           script -> (
      match values_of script with
      | Some hash :: _ as row when List.length row = 3 ->
          Hashtbl.replace store.codemode_repl_blob hash row;
          Ok []
      | _ -> Ok [])
  | _ when starts_with "DELETE FROM codemode_repl_blob" script -> (
      match literals script with
      | hash :: _ -> Hashtbl.remove store.codemode_repl_blob hash
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT OR REPLACE INTO session_part" script
    -> (
      match values_of script with
      | [ Some mid; _; Some ordinal; _; _; _; _; _ ] as row ->
          Hashtbl.replace store.session_part
            (mid, int_of_string ordinal) row;
          Ok []
      | _ -> Ok [])
  | _ when starts_with "INSERT INTO session_part" script -> (
      match values_of script with
      | [ Some mid; _; Some ordinal; _; _; _; _; _ ] as row ->
          let key = (mid, int_of_string ordinal) in
          if Hashtbl.mem store.session_part key then
            Error
              (Sqlite_error
                 "UNIQUE constraint failed: session_part.message_id, \
                  session_part.ordinal")
          else begin
            Hashtbl.replace store.session_part key row;
            Ok []
          end
      | _ -> Ok [])
  | _
    when starts_with "BEGIN IMMEDIATE" script
         && contains_sub script "session_part" ->
      (* replace_message script: DELETE + INSERTs; hex literals
         carry no ';' *)
      let result = ref (Ok []) in
      List.iter
        (fun stmt ->
          let stmt = String.trim stmt in
          if starts_with "DELETE FROM session_part" stmt then
            match literals stmt with
            | mid :: _ ->
                let doomed =
                  Hashtbl.fold
                    (fun ((m, _) as k) _ acc ->
                      if m = mid then k :: acc else acc)
                    store.session_part []
                in
                List.iter (Hashtbl.remove store.session_part) doomed
            | [] -> ()
          else if starts_with "INSERT INTO session_part" stmt then
            match values_of stmt with
            | [ Some mid; _; Some ordinal; _; _; _; _; _ ] as row ->
                let key = (mid, int_of_string ordinal) in
                if Hashtbl.mem store.session_part key then
                  result :=
                    Error
                      (Sqlite_error
                         "UNIQUE constraint failed: \
                          session_part.message_id, \
                          session_part.ordinal")
                else Hashtbl.replace store.session_part key row
            | _ -> ())
        (String.split_on_char ';' script);
      !result
  | _
    when starts_with "DELETE FROM session_part WHERE message_id"
           script
         && contains_sub script "ordinal" -> (
      match (literals script, bare_ints script) with
      | mid :: _, ordinal :: _ ->
          Hashtbl.remove store.session_part
            (mid, int_of_string ordinal)
      | _ -> ());
      Ok []
  | _
    when starts_with "DELETE FROM session_part WHERE message_id"
           script -> (
      match literals script with
      | mid :: _ ->
          let doomed =
            Hashtbl.fold
              (fun ((m, _) as k) _ acc ->
                if m = mid then k :: acc else acc)
              store.session_part []
          in
          List.iter (Hashtbl.remove store.session_part) doomed
      | [] -> ());
      Ok []
  | _
    when starts_with "DELETE FROM session_part WHERE session_id"
           script -> (
      match literals script with
      | sid :: _ ->
          let doomed =
            Hashtbl.fold
              (fun (k) row acc ->
                if List.nth row 1 = Some sid then k :: acc else acc)
              store.session_part []
          in
          List.iter (Hashtbl.remove store.session_part) doomed
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT INTO env_secret" script -> (
      match values_of script with
      | [ _id; Some name; _scope; Some scope_key; _pid; _value;
          _created; _updated ] as row ->
          let key = (scope_key, name) in
          (match Hashtbl.find_opt store.env_secret key with
           | Some old when contains_sub script "DO UPDATE SET value" ->
               (* cli set_preserving: keep id/created/scope/project *)
               Hashtbl.replace store.env_secret key
                 (List.mapi
                    (fun i cell ->
                      if i = 5 || i = 7 then List.nth row i else cell)
                    old)
           | _ -> Hashtbl.replace store.env_secret key row);
          Ok []
      | _ -> Ok [])
  | _ when starts_with "DELETE FROM env_secret WHERE scope_key" script
    -> (
      match literals script with
      | scope_key :: name :: _ ->
          Hashtbl.remove store.env_secret (scope_key, name)
      | _ -> ());
      Ok []
  | _ when starts_with "DELETE FROM env_secret WHERE project_id" script
    -> (
      match literals script with
      | project_id :: _ ->
          let doomed =
            Hashtbl.fold
              (fun k row acc ->
                if List.nth row 4 = Some project_id then k :: acc
                else acc)
              store.env_secret []
          in
          List.iter (Hashtbl.remove store.env_secret) doomed
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT OR REPLACE INTO artifact" script -> (
      match values_of script with
      | Some id :: _ as row when List.length row = 14 ->
          Hashtbl.replace store.artifact id row;
          Ok []
      | _ -> Ok [])
  | _ when starts_with "DELETE FROM artifact" script -> (
      match literals script with
      | id :: _ -> Hashtbl.remove store.artifact id
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT OR REPLACE INTO automation" script -> (
      match values_of script with
      | Some id :: _ as row when List.length row = 23 ->
          Hashtbl.replace store.automation id row;
          Ok []
      | _ -> Ok [])
  | _ when starts_with "DELETE FROM automation" script -> (
      match literals script with
      | id :: _ -> Hashtbl.remove store.automation id
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT OR REPLACE INTO blob_ref_v2" script -> (
      match values_of script with
      | [ Some s; Some m; Some b; _ ] as row ->
          Hashtbl.replace store.blob_ref_v2 (s, m, b) row;
          Ok []
      | _ -> Ok [])
  | _
    when starts_with "DELETE FROM blob_ref_v2 WHERE session_id" script
         && contains_sub script "message_id" -> (
      match literals script with
      | s :: m :: b :: _ -> Hashtbl.remove store.blob_ref_v2 (s, m, b)
      | _ -> ());
      Ok []
  | _ when starts_with "DELETE FROM blob_ref_v2 WHERE session_id" script
    -> (
      match literals script with
      | s :: _ ->
          let doomed =
            Hashtbl.fold
              (fun ((s', _, _) as k) _ acc ->
                if s' = s then k :: acc else acc)
              store.blob_ref_v2 []
          in
          List.iter (Hashtbl.remove store.blob_ref_v2) doomed
      | [] -> ());
      Ok []
  | _ when starts_with "DELETE FROM blob_ref_v2" script -> (
      match literals script with
      | b :: _ ->
          let doomed =
            Hashtbl.fold
              (fun ((_, _, b') as k) _ acc ->
                if b' = b then k :: acc else acc)
              store.blob_ref_v2 []
          in
          List.iter (Hashtbl.remove store.blob_ref_v2) doomed
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT OR REPLACE INTO blob_ref" script -> (
      match values_of script with
      | [ Some s; Some m; Some h; _ ] as row ->
          Hashtbl.replace store.blob_ref (s, m, h) row;
          Ok []
      | _ -> Ok [])
  | _
    when starts_with "DELETE FROM blob_ref WHERE session_id" script
         && contains_sub script "message_id" -> (
      match literals script with
      | s :: m :: h :: _ -> Hashtbl.remove store.blob_ref (s, m, h)
      | _ -> ());
      Ok []
  | _ when starts_with "DELETE FROM blob_ref WHERE session_id" script
    -> (
      match literals script with
      | s :: _ ->
          let doomed =
            Hashtbl.fold
              (fun ((s', _, _) as k) _ acc ->
                if s' = s then k :: acc else acc)
              store.blob_ref []
          in
          List.iter (Hashtbl.remove store.blob_ref) doomed
      | [] -> ());
      Ok []
  | _ when starts_with "DELETE FROM blob_ref" script -> (
      match literals script with
      | h :: _ ->
          let doomed =
            Hashtbl.fold
              (fun ((_, _, h') as k) _ acc ->
                if h' = h then k :: acc else acc)
              store.blob_ref []
          in
          List.iter (Hashtbl.remove store.blob_ref) doomed
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT OR REPLACE INTO blob_v2" script -> (
      match values_of script with
      | Some id :: _ as row when List.length row = 12 ->
          Hashtbl.replace store.blob_v2 id row;
          Ok []
      | _ -> Ok [])
  | _ when starts_with "INSERT INTO blob_v2" script -> (
      match values_of script with
      | Some id :: _ as row when List.length row = 12 ->
          if Hashtbl.mem store.blob_v2 id then
            Error (Sqlite_error "UNIQUE constraint failed: blob_v2.id")
          else begin
            Hashtbl.replace store.blob_v2 id row;
            Ok []
          end
      | _ -> Ok [])
  | _ when starts_with "UPDATE blob_v2" script -> (
      match List.rev (literals script) with
      | id :: rest -> (
          match Hashtbl.find_opt store.blob_v2 id with
          | Some row ->
              let lits = List.rev rest in
              let name_v, rest =
                if contains_sub script "name = " then
                  match lits with
                  | v :: t -> (Some v, t)
                  | [] -> (None, [])
                else (None, lits)
              in
              let meta_v =
                if contains_sub script "metadata = " then
                  match rest with v :: _ -> Some v | [] -> None
                else None
              in
              let updated =
                match List.rev (bare_ints script) with
                | u :: _ -> Some u
                | [] -> List.nth row 11
              in
              let row =
                match name_v with
                | Some v ->
                    set_col row blob_v2_columns "name" (Some v)
                | None -> row
              in
              let row =
                match meta_v with
                | Some v ->
                    set_col row blob_v2_columns "metadata" (Some v)
                | None -> row
              in
              Hashtbl.replace store.blob_v2 id
                (set_col row blob_v2_columns "time_updated" updated);
              Ok []
          | None -> Ok [])
      | [] -> Ok [])
  | _ when starts_with "DELETE FROM blob_v2" script -> (
      match literals script with
      | id :: _ -> Hashtbl.remove store.blob_v2 id
      | [] -> ());
      Ok []
  | _ when starts_with "INSERT OR REPLACE INTO blob" script -> (
      match values_of script with
      | Some hash :: _ as row when List.length row = 7 ->
          Hashtbl.replace store.blob hash row;
          Ok []
      | _ -> Ok [])
  | _ when starts_with "DELETE FROM blob" script -> (
      match literals script with
      | hash :: _ -> Hashtbl.remove store.blob hash
      | [] -> ());
      Ok []
  | _
    when starts_with "BEGIN IMMEDIATE" script
         || starts_with "INSERT INTO space" script
         || starts_with "DELETE FROM space" script ->
      (* space scripts: one statement, a BEGIN..COMMIT batch, or
         purge DELETE + floor INSERT; hex literals carry no ';' *)
      List.iter
        (fun stmt ->
          let stmt = String.trim stmt in
          if starts_with "INSERT INTO space" stmt then
            match values_of stmt with
            | [ Some space; Some key; value; revision ] -> (
                match Hashtbl.find_opt store.space (space, key) with
                | Some old when contains_sub stmt "DO NOTHING" ->
                    ignore old
                | Some old
                  when contains_sub stmt
                         "revision = excluded.revision" ->
                    ignore old;
                    Hashtbl.replace store.space (space, key)
                      [ Some space; Some key; value; revision ]
                | Some old ->
                    (* value-only update keeps revision *)
                    Hashtbl.replace store.space (space, key)
                      [ Some space; Some key; value; List.nth old 3 ]
                | None ->
                    Hashtbl.replace store.space (space, key)
                      [ Some space; Some key; value; revision ])
            | _ -> ()
          else if starts_with "DELETE FROM space" stmt then
            match (literals stmt, List.rev (bare_ints stmt)) with
            | space :: _, highest :: _ ->
                let highest = int_of_opt (Some highest) in
                let doomed =
                  Hashtbl.fold
                    (fun (sp, key) row acc ->
                      match row with
                      | [ _; _; None; revision ]
                        when sp = space
                             && int_of_opt revision <= highest ->
                          (sp, key) :: acc
                      | _ -> acc)
                    store.space []
                in
                List.iter (Hashtbl.remove store.space) doomed
            | _ -> ())
        (String.split_on_char ';' script);
      Ok []
  | _ when starts_with "INSERT INTO event " script -> Ok []
  | _ -> Ok []

let query_one store _columns rest =
  store.calls <- store.calls + 1;
  if starts_with "FROM event_sequence" rest then
    match literals rest with
    | agg :: _ -> (
        match Hashtbl.find_opt store.event_seq agg with
        | Some (seq, owner) ->
            if List.mem "owner_id" _columns then Ok (Some [ owner ])
            else Ok (Some [ Some (string_of_int seq) ])
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM account_state" rest then
    match store.account_state with
    | Some (account, org) -> Ok (Some [ account; org ])
    | None -> Ok None
  else if starts_with "FROM project WHERE" rest then
    match literals rest with
    | id :: _ -> (
        match Hashtbl.find_opt store.project id with
        | Some row -> Ok (Some (project_cols row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM workspace" rest then
    match literals rest with
    | id :: _ -> (
        match Hashtbl.find_opt store.workspace id with
        | Some row -> Ok (Some (workspace_cols row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM project_directory" rest then
    match literals rest with
    | project :: directory :: _ -> (
        match
          Hashtbl.find_opt store.project_directory (project, directory)
        with
        | Some row ->
            Ok (Some (cols_of project_directory_columns row _columns))
        | None -> Ok None)
    | _ -> Ok None
  else if starts_with "FROM instruction_state" rest then
    match literals rest with
    | sid :: _ -> (
        match Hashtbl.find_opt store.instruction_state sid with
        | Some row ->
            Ok (Some (cols_of instruction_state_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM instruction_blob" rest then
    match literals rest with
    | hash :: _ -> (
        match Hashtbl.find_opt store.instruction_blob hash with
        | Some value -> Ok (Some [ value ])
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM job" rest then
    match literals rest with
    | nid :: _ -> (
        match Hashtbl.find_opt store.job nid with
        | Some row -> Ok (Some (cols_of job_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM account" rest then
    match literals rest with
    | id :: _ -> (
        match Hashtbl.find_opt store.account id with
        | Some row ->
            Ok (Some (cols_of account_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM control_account" rest then
    match literals rest with
    | email :: url :: _ -> (
        match Hashtbl.find_opt store.control_account (email, url) with
        | Some row ->
            Ok (Some (cols_of control_account_columns row _columns))
        | None -> Ok None)
    | _ -> Ok None
  else if starts_with "FROM event" rest then
    match literals rest with
    | id :: _ -> (
        match Hashtbl.find_opt store.event id with
        | Some row -> Ok (Some (cols_of event_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM session_asset" rest then
    match literals rest with
    | id :: _ -> (
        match Hashtbl.find_opt store.session_asset id with
        | Some row ->
            Ok (Some (cols_of session_asset_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM env_secret" rest then
    match literals rest with
    | scope_key :: name :: _ -> (
        match Hashtbl.find_opt store.env_secret (scope_key, name) with
        | Some row ->
            Ok (Some (cols_of env_secret_columns row _columns))
        | None -> Ok None)
    | _ -> Ok None
  else if starts_with "FROM artifact" rest then
    match literals rest with
    | id :: _ -> (
        match Hashtbl.find_opt store.artifact id with
        | Some row ->
            Ok (Some (cols_of artifact_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM automation" rest then
    match literals rest with
    | id :: _ -> (
        match Hashtbl.find_opt store.automation id with
        | Some row ->
            Ok (Some (cols_of automation_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM session_part" rest then
    match (literals rest, bare_ints rest) with
    | mid :: _, ordinal :: _ -> (
        match
          Hashtbl.find_opt store.session_part
            (mid, int_of_string ordinal)
        with
        | Some row ->
            Ok (Some (cols_of session_part_columns row _columns))
        | None -> Ok None)
    | _ -> Ok None
  else if starts_with "FROM codemode_repl_session" rest then
    match literals rest with
    | sid :: _ -> (
        match Hashtbl.find_opt store.codemode_repl_session sid with
        | Some row ->
            Ok
              (Some
                 (cols_of codemode_repl_session_columns row
                    _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM codemode_repl_blob" rest then
    match literals rest with
    | hash :: _ -> (
        match Hashtbl.find_opt store.codemode_repl_blob hash with
        | Some row ->
            Ok
              (Some
                 (cols_of codemode_repl_blob_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM blob_ref_v2" rest then
    match literals rest with
    | blob_id :: _ ->
        if
          Hashtbl.fold
            (fun (_, _, b) _ acc -> acc || b = blob_id)
            store.blob_ref_v2 false
        then Ok (Some [ Some blob_id ])
        else Ok None
    | [] -> Ok None
  else if starts_with "FROM blob_v2 WHERE hash" rest then
    match literals rest with
    | hash :: _ -> (
        match
          Hashtbl.fold
            (fun id row acc ->
              match acc with
              | Some _ -> acc
              | None ->
                  if List.nth row 2 = Some hash then Some id
                  else None)
            store.blob_v2 None
        with
        | Some id -> Ok (Some [ Some id ])
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM blob_v2" rest then
    match literals rest with
    | id :: _ -> (
        match Hashtbl.find_opt store.blob_v2 id with
        | Some row ->
            Ok (Some (cols_of blob_v2_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM blob" rest then
    match literals rest with
    | hash :: _ -> (
        match Hashtbl.find_opt store.blob hash with
        | Some row -> Ok (Some (cols_of blob_columns row _columns))
        | None -> Ok None)
    | [] -> Ok None
  else if starts_with "FROM space" rest then
    match literals rest with
    | space :: key :: _ -> (
        match Hashtbl.find_opt store.space (space, key) with
        | Some row -> Ok (Some (cols_of space_columns row _columns))
        | None -> Ok None)
    | _ -> Ok None
  else
  match literals rest with
  | key :: _ -> (
      match Hashtbl.find_opt store.table key with
      | Some value -> Ok (Some [ Some value ])
      | None -> Ok (Some [ None ]))
  | [] -> Ok None

let query store _columns rest =
  store.calls <- store.calls + 1;
  if starts_with "FROM permission" rest then
    match literals rest with
    | project :: _ ->
        Ok
          (store.permission
           |> List.filter (fun (_, pr, _, _, _, _) -> pr = project)
           |> List.map (fun (id, pr, a, r, c, u) ->
                  [ Some id; Some pr; Some a; Some r;
                    Some (Int64.to_string c); Some (Int64.to_string u) ]))
    | [] -> Ok []
  else if rest = "FROM project" then
    Ok
      (Hashtbl.fold
         (fun _ row acc -> project_cols row _columns :: acc)
         store.project [])
  else if starts_with "FROM workspace" rest then
    Ok
      (Hashtbl.fold
         (fun _ row acc -> workspace_cols row _columns :: acc)
         store.workspace [])
  else if starts_with "FROM project_directory" rest then
    match literals rest with
    | project :: _ ->
        Ok
          (Hashtbl.fold
             (fun (pr, _) row acc ->
               if pr = project then row :: acc else acc)
             store.project_directory []
          |> List.sort (fun a b ->
                 (* time_created DESC, directory ASC *)
                 match (a, b) with
                 | [ _; Some da; _; _; ca ], [ _; Some db; _; _; cb ]
                   -> (
                     match
                       Int64.compare (int_of_opt cb) (int_of_opt ca)
                     with
                     | 0 -> String.compare da db
                     | n -> n)
                 | _ -> 0)
          |> List.map (fun row ->
                 cols_of project_directory_columns row _columns))
    | [] -> Ok []
  else if starts_with "FROM space" rest then
    if contains_sub rest "<>" then
      Ok
        (Hashtbl.fold
           (fun (sp, _) row acc ->
             if sp <> "" then row :: acc else acc)
           store.space []
        |> List.sort (fun a b ->
               match (a, b) with
               | [ Some sa; _; _; ra ], [ Some sb; _; _; rb ] -> (
                   match String.compare sa sb with
                   | 0 -> Int64.compare (int_of_opt ra) (int_of_opt rb)
                   | n -> n)
               | _ -> 0)
        |> List.map (fun row -> cols_of space_columns row _columns))
    else
      Ok
        (Hashtbl.fold
           (fun (sp, _) row acc ->
             if sp = "" then
               cols_of space_columns row _columns :: acc
             else acc)
           store.space [])
  else if starts_with "FROM instruction_entry" rest then
    match literals rest with
    | sid :: _ ->
        Ok
          (Hashtbl.fold
             (fun (s, _) row acc ->
               if s = sid then
                 cols_of instruction_entry_columns row _columns :: acc
               else acc)
             store.instruction_entry [])
    | [] -> Ok []
  else if starts_with "FROM session_inbox" rest then
    Ok
      (Hashtbl.fold (fun _ row acc -> row :: acc) store.session_inbox []
      |> List.sort (fun a b ->
             Int64.compare
               (int_of_opt (List.nth a 5))
               (int_of_opt (List.nth b 5)))
      |> List.map (fun row ->
             cols_of session_inbox_columns row _columns))
  else if starts_with "FROM job" rest then
    match literals rest with
    | sid :: _ ->
        Ok
          (Hashtbl.fold
             (fun _ row acc ->
               if List.nth row 2 = Some sid then row :: acc else acc)
             store.job []
          |> List.sort (fun a b ->
                 (* time_created ASC, notification_id ASC *)
                 match
                   Int64.compare
                     (int_of_opt (List.nth a 10))
                     (int_of_opt (List.nth b 10))
                 with
                 | 0 -> (
                     match (List.nth a 0, List.nth b 0) with
                     | Some x, Some y -> String.compare x y
                     | _ -> 0)
                 | n -> n)
          |> List.map (fun row -> cols_of job_columns row _columns))
    | [] -> Ok []
  else if starts_with "FROM account" rest then
    Ok
      (Hashtbl.fold (fun _ row acc -> row :: acc) store.account []
      |> List.sort (fun a b ->
             match
               Int64.compare
                 (int_of_opt (List.nth a 6))
                 (int_of_opt (List.nth b 6))
             with
             | 0 -> (
                 match (List.nth a 0, List.nth b 0) with
                 | Some x, Some y -> String.compare x y
                 | _ -> 0)
             | n -> n)
      |> List.map (fun row -> cols_of account_columns row _columns))
  else if starts_with "FROM control_account" rest then
    Ok
      (Hashtbl.fold
         (fun _ row acc -> row :: acc)
         store.control_account []
      |> List.sort (fun a b ->
             match (List.nth a 0, List.nth b 0) with
             | Some x, Some y -> (
                 match String.compare x y with
                 | 0 -> (
                     match (List.nth a 1, List.nth b 1) with
                     | Some u, Some v -> String.compare u v
                     | _ -> 0)
                 | n -> n)
             | _ -> 0)
      |> List.map (fun row ->
             cols_of control_account_columns row _columns))
  else if starts_with "FROM event" rest then
    match literals rest with
    | agg :: _ ->
        Ok
          (Hashtbl.fold
             (fun _ row acc ->
               if List.nth row 1 = Some agg then row :: acc
               else acc)
             store.event []
          |> List.sort (fun a b ->
                 match
                   Int64.compare
                     (int_of_opt (List.nth a 2))
                     (int_of_opt (List.nth b 2))
                 with
                 | 0 -> (
                     match (List.nth a 0, List.nth b 0) with
                     | Some x, Some y -> String.compare x y
                     | _ -> 0)
                 | n -> n)
          |> List.map (fun row -> cols_of event_columns row _columns))
    | [] -> Ok []
  else if starts_with "FROM session_asset" rest then
    match literals rest with
    | sid :: _ when contains_sub rest "message_id" ->
        let n =
          Hashtbl.fold
            (fun _ row acc ->
              if List.nth row 2 = Some sid then acc + 1 else acc)
            store.session_asset 0
        in
        Ok [ [ Some (string_of_int n) ] ]
    | sid :: _ ->
        Ok
          (Hashtbl.fold
             (fun _ row acc ->
               if List.nth row 1 = Some sid then row :: acc
               else acc)
             store.session_asset []
          |> List.sort (fun a b ->
                 match
                   Int64.compare
                     (int_of_opt (List.nth a 3))
                     (int_of_opt (List.nth b 3))
                 with
                 | 0 -> (
                     match
                       Int64.compare
                         (int_of_opt (List.nth a 4))
                         (int_of_opt (List.nth b 4))
                     with
                     | 0 -> (
                         match (List.nth a 0, List.nth b 0) with
                         | Some x, Some y -> String.compare x y
                         | _ -> 0)
                     | n -> n)
                 | n -> n)
          |> List.map (fun row ->
                 cols_of session_asset_columns row _columns))
    | [] -> Ok []
  else if starts_with "FROM session_part" rest then
    let rows =
      Hashtbl.fold (fun _ row acc -> row :: acc) store.session_part []
    in
    let rows =
      if contains_sub rest "WHERE message_id" then
        match literals rest with
        | mid :: _ ->
            List.filter (fun row -> List.nth row 0 = Some mid) rows
        | [] -> []
      else if contains_sub rest "WHERE session_id" then
        match literals rest with
        | sid :: _ ->
            List.filter (fun row -> List.nth row 1 = Some sid) rows
        | [] -> []
      else rows
    in
    Ok
      (rows
      |> List.sort (fun a b ->
             (* session_id, message_id, ordinal; message-only
                queries reduce to ordinal within one message *)
             match (List.nth a 1, List.nth b 1) with
             | Some x, Some y when x <> y -> String.compare x y
             | _ -> (
                 match (List.nth a 0, List.nth b 0) with
                 | Some x, Some y when x <> y -> String.compare x y
                 | _ ->
                     Int64.compare
                       (int_of_opt (List.nth a 2))
                       (int_of_opt (List.nth b 2))))
      |> List.map (fun row ->
             cols_of session_part_columns row _columns))
  else if starts_with "FROM codemode_repl_session" rest then
    Ok
      (Hashtbl.fold
         (fun _ row acc -> row :: acc)
         store.codemode_repl_session []
      |> List.sort (fun a b ->
             String.compare
               (Option.value (List.nth a 0) ~default:"")
               (Option.value (List.nth b 0) ~default:""))
      |> List.map (fun row ->
             cols_of codemode_repl_session_columns row _columns))
  else if starts_with "FROM codemode_repl_blob_ref" rest then
    match literals rest with
    | sid :: _ ->
        Ok
          (Hashtbl.fold
             (fun (s, _) row acc ->
               if s = sid then row :: acc else acc)
             store.codemode_repl_blob_ref []
          |> List.sort (fun a b ->
                 String.compare
                   (Option.value (List.nth a 1) ~default:"")
                   (Option.value (List.nth b 1) ~default:""))
          |> List.map (fun row ->
                 cols_of codemode_repl_blob_ref_columns row
                   _columns))
    | [] -> Ok []
  else if starts_with "FROM codemode_repl_blob" rest then
    Ok
      (Hashtbl.fold
         (fun _ row acc -> row :: acc)
         store.codemode_repl_blob []
      |> List.sort (fun a b ->
             String.compare
               (Option.value (List.nth a 0) ~default:"")
               (Option.value (List.nth b 0) ~default:""))
      |> List.map (fun row ->
             cols_of codemode_repl_blob_columns row _columns))
  else if starts_with "FROM env_secret" rest then
    let project_id =
      if contains_sub rest "project_id" then
        match literals rest with pid :: _ -> Some pid | [] -> None
      else None
    in
    Ok
      (Hashtbl.fold (fun _ row acc -> row :: acc) store.env_secret []
      |> List.filter (fun row ->
             match project_id with
             | None -> true
             | Some pid ->
                 List.nth row 2 = Some "global"
                 || List.nth row 4 = Some pid)
      |> List.sort (fun a b ->
             match
               String.compare
                 (Option.value (List.nth a 1) ~default:"")
                 (Option.value (List.nth b 1) ~default:"")
             with
             | 0 ->
                 String.compare
                   (Option.value (List.nth a 2) ~default:"")
                   (Option.value (List.nth b 2) ~default:"")
             | n -> n)
      |> List.map (fun row -> cols_of env_secret_columns row _columns))
  else if starts_with "FROM artifact" rest then
    Ok
      (Hashtbl.fold (fun _ row acc -> row :: acc) store.artifact []
      |> List.sort (fun a b ->
             match
               Int64.compare
                 (int_of_opt (List.nth b 13))
                 (int_of_opt (List.nth a 13))
             with
             | 0 -> (
                 match (List.nth a 0, List.nth b 0) with
                 | Some x, Some y -> String.compare x y
                 | _ -> 0)
             | n -> n)
      |> List.map (fun row -> cols_of artifact_columns row _columns))
  else if starts_with "FROM automation" rest then
    Ok
      (Hashtbl.fold (fun _ row acc -> row :: acc) store.automation []
      |> List.sort (fun a b ->
             match
               Int64.compare
                 (int_of_opt (List.nth a 21))
                 (int_of_opt (List.nth b 21))
             with
             | 0 -> (
                 match (List.nth a 0, List.nth b 0) with
                 | Some x, Some y -> String.compare x y
                 | _ -> 0)
             | n -> n)
      |> List.map (fun row ->
             cols_of automation_columns row _columns))
  else if starts_with "FROM blob_ref_v2" rest then
    match literals rest with
    | key :: _ ->
        let by_session = contains_sub rest "session_id" in
        Ok
          (Hashtbl.fold
             (fun _ row acc ->
               if
                 (if by_session then List.nth row 0 = Some key
                  else List.nth row 2 = Some key)
               then row :: acc
               else acc)
             store.blob_ref_v2 []
          |> List.sort (fun a b ->
                 match
                   Int64.compare
                     (int_of_opt (List.nth a 3))
                     (int_of_opt (List.nth b 3))
                 with
                 | 0 -> (
                     match (List.nth a 1, List.nth b 1) with
                     | Some x, Some y -> String.compare x y
                     | _ -> 0)
                 | n -> n)
          |> List.map (fun row ->
                 cols_of blob_ref_v2_columns row _columns))
    | [] -> Ok []
  else if starts_with "FROM blob_ref" rest then
    match literals rest with
    | key :: _ ->
        let by_session = contains_sub rest "session_id" in
        Ok
          (Hashtbl.fold
             (fun _ row acc ->
               if
                 (if by_session then List.nth row 0 = Some key
                  else List.nth row 2 = Some key)
               then row :: acc
               else acc)
             store.blob_ref []
          |> List.sort (fun a b ->
                 match
                   Int64.compare
                     (int_of_opt (List.nth a 3))
                     (int_of_opt (List.nth b 3))
                 with
                 | 0 -> (
                     match (List.nth a 1, List.nth b 1) with
                     | Some x, Some y -> String.compare x y
                     | _ -> 0)
                 | n -> n)
          |> List.map (fun row ->
                 cols_of blob_ref_columns row _columns))
    | [] -> Ok []
  else if starts_with "FROM blob_v2" rest then
    Ok
      (Hashtbl.fold (fun _ row acc -> row :: acc) store.blob_v2 []
      |> List.sort (fun a b ->
             match
               Int64.compare
                 (int_of_opt (List.nth b 10))
                 (int_of_opt (List.nth a 10))
             with
             | 0 -> (
                 match (List.nth a 0, List.nth b 0) with
                 | Some x, Some y -> String.compare x y
                 | _ -> 0)
             | n -> n)
      |> List.map (fun row -> cols_of blob_v2_columns row _columns))
  else if starts_with "FROM blob" rest then
    Ok
      (Hashtbl.fold (fun _ row acc -> row :: acc) store.blob []
      |> List.sort (fun a b ->
             match
               Int64.compare
                 (int_of_opt (List.nth a 6))
                 (int_of_opt (List.nth b 6))
             with
             | 0 -> (
                 match (List.nth a 0, List.nth b 0) with
                 | Some x, Some y -> String.compare x y
                 | _ -> 0)
             | n -> n)
      |> List.map (fun row -> cols_of blob_columns row _columns))
  else if starts_with "FROM machine" rest then
    Ok
      (Hashtbl.fold
         (fun name key acc -> [ Some name; key ] :: acc)
         store.machine [])
  else Ok []

type durable_event = {
  event_id : string;
  aggregate_id : string;
  seq : int;
  created : int64;
  type_ : string;
  data : Json.t;
}

let event_latest_seq store aggregate_id =
  match Hashtbl.find_opt store.event_seq aggregate_id with
  | Some (seq, _) when seq >= 0 -> Some seq
  | _ -> None

let event_append store ~aggregate_id ~type_ ~data =
  let seq =
    match event_latest_seq store aggregate_id with
    | Some latest -> latest + 1
    | None -> 0
  in
  let owner =
    match Hashtbl.find_opt store.event_seq aggregate_id with
    | Some (_, owner) -> owner
    | None -> None
  in
  Hashtbl.replace store.event_seq aggregate_id (seq, owner);
  Ok
    { event_id = "evt_stub"; aggregate_id; seq; created = now_ms ();
      type_; data }

(* phase 11 worktree sqlite-path stub: same semantics as
   sqlite_store worktree_* (list order, create conflict rules,
   absolute directory check).  The duck dispatch itself lives in
   the real sqlite_store and cannot compile standalone; tests
   exercise Duck_db.worktree_* through Duck_backend for duck. *)
type worktree_entry = { directory : string; strategy : string option }

let worktree_absolute directory =
  if String.length directory > 0 && directory.[0] = '/' then
    Ok directory
  else Error (Invalid ("Path is not absolute: " ^ directory))

let worktree_list store ~project_id =
  Ok
    (Hashtbl.fold
       (fun (pr, directory) row acc ->
         if pr = project_id then (directory, row) :: acc else acc)
       store.worktree []
    |> List.sort (fun (da, ra) (db, rb) ->
           match
             Int64.compare
               (int_of_opt (List.nth rb 3))
               (int_of_opt (List.nth ra 3))
           with
           | 0 -> String.compare da db
           | n -> n)
    |> List.map (fun (directory, row) ->
           { directory; strategy = List.nth row 2 }))

let worktree_find store ~project_id ~directory =
  match worktree_absolute directory with
  | Error _ as e -> e
  | Ok directory -> (
      match Hashtbl.find_opt store.worktree (project_id, directory) with
      | Some row -> Ok (Some { directory; strategy = List.nth row 2 })
      | None -> Ok None)

let worktree_create store ~project_id ~directory ?strategy
    ?(replace = false) () =
  match worktree_absolute directory with
  | Error _ as e -> e
  | Ok directory -> (
      match Hashtbl.find_opt store.worktree (project_id, directory) with
      | None ->
          Hashtbl.replace store.worktree (project_id, directory)
            [ Some project_id; Some directory; strategy;
              Some (Int64.to_string (now_ms ())) ];
          Ok true
      | Some old ->
          let lands =
            replace || (strategy <> None && List.nth old 2 = None)
          in
          if lands then
            Hashtbl.replace store.worktree (project_id, directory)
              [ Some project_id; Some directory; strategy;
                List.nth old 3 ];
          Ok lands)

let worktree_remove store ~project_id ~directory =
  match worktree_absolute directory with
  | Error _ as e -> e
  | Ok directory ->
      if Hashtbl.mem store.worktree (project_id, directory) then begin
        Hashtbl.remove store.worktree (project_id, directory);
        Ok true
      end
      else Ok false

(* phase 15: blob_v2_remove sqlite path runs in a transaction *)
let transaction _store f = Ok (f ())

(* phase 19: project_store.remove cascade calls this; the stub
   has no session rows, so it is a no-op success. *)
let remove_session _store _session_id = Ok ()

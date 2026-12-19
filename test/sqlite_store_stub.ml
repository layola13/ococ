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
  else if starts_with "FROM project" rest then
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
  else if starts_with "FROM project" rest then
    Ok
      (Hashtbl.fold
         (fun _ row acc -> project_cols row _columns :: acc)
         store.project [])
  else if starts_with "FROM workspace" rest then
    Ok
      (Hashtbl.fold
         (fun _ row acc -> workspace_cols row _columns :: acc)
         store.workspace [])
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

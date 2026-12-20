(* Stub face for lib/sqlite_store.ml: exactly the surface
   lib/blob_store.ml uses (exec/query/query_one/transaction/
   sql_text/sql_text_opt/error_to_string/now_ms), modeled as an
   in-memory blob_v2/blob_ref_v2 store that interprets the SQL
   text blob_store builds. The real module (3638 lines, sqlite3
   CLI child process) is not ported yet; the SLA BsHost mirrors
   this interpreter statement for statement, and both sides log
   every statement so SQL construction is differentially checked
   byte for byte (see sla/GAPS.md ADnext-blob_store-1).
   sql_text/sql_text_opt/hex_encode/error_to_string are verbatim
   from lib/sqlite_store.ml lines 19-29 and 49-69. Failure knobs
   (fail_exec/fail_query/fail_begin/fail_commit, consumed once)
   model the Error results the real store returns for a busy or
   broken database; now_ms is scripted instead of the wall
   clock. *)

type error =
  | Sqlite_error of string
  | Not_found of string
  | Decode_error of string
  | Invalid of string

let error_to_string = function
  | Sqlite_error message -> message
  | Not_found id -> "not found: " ^ id
  | Decode_error message -> message
  | Invalid message -> message

let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"
let sql_text_opt = function None -> "NULL" | Some s -> sql_text s

(* --- scripted clock (Message.now_ms face) --- *)

let now_ref = ref 0L
let set_now v = now_ref := v
let now_ms () = !now_ref

(* --- store --- *)

type t = {
  mutable rows : string option array list;
  mutable refs : string list;
  mutable in_transaction : bool;
  mutable fail_exec : string option;
  mutable fail_query : string option;
  mutable fail_query_skip : int;
  mutable fail_begin : string option;
  mutable fail_commit : string option;
  mutable log : string list;
}

let create () =
  {
    rows = [];
    refs = [];
    in_transaction = false;
    fail_exec = None;
    fail_query = None;
    fail_query_skip = 0;
    fail_begin = None;
    fail_commit = None;
    log = [];
  }

let seed_row store fields = store.rows <- store.rows @ [ Array.of_list fields ]
let seed_ref store blob_id = store.refs <- store.refs @ [ blob_id ]
let set_fail_exec store msg = store.fail_exec <- Some msg
let set_fail_query store msg = store.fail_query <- Some msg

(* Fail the (skip+1)-th next query instead of the next one. *)
let set_fail_query_after store skip msg =
  store.fail_query_skip <- skip;
  store.fail_query <- Some msg
let set_fail_begin store msg = store.fail_begin <- Some msg
let set_fail_commit store msg = store.fail_commit <- Some msg
let take_log store =
  let entries = List.rev store.log in
  store.log <- [];
  entries

let dump_rows store = List.map Array.to_list store.rows
let dump_refs store = store.refs

let note store entry = store.log <- entry :: store.log

(* --- small SQL-text helpers (mirrored in blob_store.sla) --- *)

let contains hay needle =
  let h = String.length hay and n = String.length needle in
  let rec go i = i + n <= h && (String.sub hay i n = needle || go (i + 1)) in
  n = 0 || go 0

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let trim s =
  let n = String.length s in
  let i = ref 0 and j = ref (n - 1) in
  while !i < n && s.[!i] = ' ' do
    incr i
  done;
  while !j >= !i && s.[!j] = ' ' do
    decr j
  done;
  if !j < !i then "" else String.sub s !i (!j - !i + 1)

let hex_decode s =
  let digit c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> 0
  in
  String.init (String.length s / 2) (fun i ->
      Char.chr ((digit s.[2 * i] * 16) + digit s.[(2 * i) + 1]))

(* Every CAST(x'<hex>' AS TEXT) literal in [s], decoded, in order. *)
let cast_values s =
  let marker = "CAST(x'" in
  let m = String.length marker and n = String.length s in
  let rec go i acc =
    if i + m > n then List.rev acc
    else if String.sub s i m = marker then begin
      let j = ref (i + m) in
      while !j < n && s.[!j] <> '\'' do
        incr j
      done;
      let hex = String.sub s (i + m) (!j - i - m) in
      go (!j + 1) (hex_decode hex :: acc)
    end
    else go (i + 1) acc
  in
  go 0 []

let parse_value text =
  let text = trim text in
  if text = "NULL" then None
  else if starts_with text "CAST(x'" then
    match cast_values text with value :: _ -> Some value | [] -> None
  else Some text

(* SQLite CAST(<text> AS INTEGER): leading spaces, optional sign,
   digit prefix; no digits means 0. *)
let cast_int text =
  let n = String.length text in
  let i = ref 0 in
  while !i < n && text.[!i] = ' ' do
    incr i
  done;
  let sign = ref 1 in
  if !i < n && (text.[!i] = '-' || text.[!i] = '+') then begin
    if text.[!i] = '-' then sign := -1;
    incr i
  end;
  let value = ref 0 and any = ref false in
  while !i < n && text.[!i] >= '0' && text.[!i] <= '9' do
    value := (!value * 10) + (Char.code text.[!i] - Char.code '0');
    any := true;
    incr i
  done;
  if not !any then 0 else !sign * !value

let column_index = function
  | "id" -> 0
  | "session_id" -> 1
  | "hash" -> 2
  | "mime" -> 3
  | "bytes" -> 4
  | "name" -> 5
  | "width" -> 6
  | "height" -> 7
  | "duration_ms" -> 8
  | "metadata" -> 9
  | "time_created" -> 10
  | "time_updated" -> 11
  | "blob_id" -> 0
  | _ -> -1

let parse_limit rest =
  let marker = " LIMIT " in
  let m = String.length marker and n = String.length rest in
  let rec find i =
    if i + m > n then None
    else if String.sub rest i m = marker then
      Some (cast_int (String.sub rest (i + m) (n - i - m)))
    else find (i + 1)
  in
  find 0

let apply_limit limit rows =
  match limit with
  | None -> rows
  | Some n when n < 0 -> rows
  | Some n ->
      let rec take k = function
        | [] -> []
        | _ when k <= 0 -> []
        | row :: rest -> row :: take (k - 1) rest
      in
      take n rows

(* --- exec --- *)

let exec store script =
  note store ("exec: " ^ script);
  match store.fail_exec with
  | Some message ->
      store.fail_exec <- None;
      Error (Sqlite_error message)
  | None ->
      if starts_with script "INSERT INTO blob_v2 " then begin
        let open_paren = String.index script '(' in
        let values_at =
          let marker = "VALUES (" in
          let rec find i =
            if String.sub script i (String.length marker) = marker then i
            else find (i + 1)
          in
          find open_paren
        in
        let body_start = values_at + String.length "VALUES (" in
        let body_end = String.length script - 2 (* ");" *) in
        let body = String.sub script body_start (body_end - body_start) in
        let values =
          List.map parse_value (String.split_on_char ',' body)
        in
        let id = match values with Some id :: _ -> id | _ -> "" in
        if
          List.exists
            (fun row -> row.(0) = Some id)
            store.rows
        then Error (Sqlite_error "UNIQUE constraint failed: blob_v2.id")
        else begin
          store.rows <- store.rows @ [ Array.of_list values ];
          Ok []
        end
      end
      else if starts_with script "UPDATE blob_v2 SET " then begin
        let casts = cast_values script in
        let id = match List.rev casts with last :: _ -> last | [] -> "" in
        let set_start = String.length "UPDATE blob_v2 SET " in
        let where_marker = " WHERE id = " in
        let where_at =
          let rec find i =
            if
              String.sub script i (String.length where_marker) = where_marker
            then i
            else find (i + 1)
          in
          find set_start
        in
        let assignments =
          String.split_on_char ','
            (String.sub script set_start (where_at - set_start))
        in
        List.iter
          (fun row ->
            if row.(0) = Some id then
              List.iter
                (fun assignment ->
                  match String.split_on_char '=' assignment with
                  | [ column; value ] ->
                      let index = column_index (trim column) in
                      if index >= 0 then row.(index) <- parse_value value
                  | _ -> ())
                assignments)
          store.rows;
        Ok []
      end
      else if starts_with script "DELETE FROM blob_v2 WHERE id = " then begin
        let id =
          match cast_values script with value :: _ -> value | [] -> ""
        in
        store.rows <-
          List.filter (fun row -> row.(0) <> Some id) store.rows;
        Ok []
      end
      else Error (Sqlite_error ("stub: unrecognized exec: " ^ script))

(* --- query --- *)

let row_matches rest casts row =
  if contains rest "WHERE id = " then
    match casts with id :: _ -> row.(0) = Some id | [] -> false
  else if contains rest "WHERE hash = " then
    match casts with hash :: _ -> row.(2) = Some hash | [] -> false
  else begin
    let pending = ref casts in
    let take () =
      match !pending with
      | value :: rest_values ->
          pending := rest_values;
          value
      | [] -> ""
    in
    let ok = ref true in
    if contains rest "session_id = CAST" then begin
      let session_id = take () in
      if row.(1) <> Some session_id then ok := false
    end;
    if contains rest "substr(mime" then begin
      let mime = take () in
      let _again = take () in
      match row.(3) with
      | Some value when starts_with value mime -> ()
      | _ -> ok := false
    end;
    let previous = contains rest "(time_created > CAST" in
    let next = contains rest "(time_created < CAST" in
    if previous || next then begin
      let time = cast_int (take ()) in
      let _again = cast_int (take ()) in
      let anchor_id = take () in
      match (row.(10), row.(0)) with
      | Some created, Some id ->
          let created = cast_int created in
          let passes =
            if previous then
              created > time || (created = time && id < anchor_id)
            else created < time || (created = time && id > anchor_id)
          in
          if not passes then ok := false
      | _ -> ok := false
    end;
    !ok
  end

let compare_opt_text a b =
  match (a, b) with
  | None, None -> 0
  | None, Some _ -> -1
  | Some _, None -> 1
  | Some x, Some y -> String.compare x y

let compare_rows previous a b =
  let time_a =
    match a.(10) with Some value -> Some (cast_int value) | None -> None
  in
  let time_b =
    match b.(10) with Some value -> Some (cast_int value) | None -> None
  in
  let by_time =
    match (time_a, time_b) with
    | None, None -> 0
    | None, Some _ -> -1
    | Some _, None -> 1
    | Some x, Some y -> compare x y
  in
  if previous then
    (* ORDER BY time_created ASC, id DESC *)
    if by_time <> 0 then by_time else compare_opt_text b.(0) a.(0)
  else if by_time <> 0 then -by_time
  else compare_opt_text a.(0) b.(0)

let rec query store columns rest =
  note store ("query: [" ^ String.concat "," columns ^ "] " ^ rest);
  match store.fail_query with
  | Some message when store.fail_query_skip <= 0 ->
      store.fail_query <- None;
      Error (Sqlite_error message)
  | Some _ ->
      store.fail_query_skip <- store.fail_query_skip - 1;
      query_body store columns rest
  | None -> query_body store columns rest

and query_body store columns rest =
      if contains rest "FROM blob_ref_v2" then begin
        let blob_id =
          match cast_values rest with value :: _ -> value | [] -> ""
        in
        let rows =
          List.filter (fun ref_id -> ref_id = blob_id) store.refs
          |> List.map (fun ref_id -> [ Some ref_id ])
        in
        Ok (apply_limit (parse_limit rest) rows)
      end
      else if contains rest "FROM blob_v2" then begin
        let casts = cast_values rest in
        let rows =
          List.filter (row_matches rest casts) store.rows
        in
        let rows =
          if contains rest "ORDER BY time_created ASC, id DESC" then
            List.stable_sort (compare_rows true) rows
          else if contains rest "ORDER BY time_created DESC, id ASC" then
            List.stable_sort (compare_rows false) rows
          else rows
        in
        let rows = apply_limit (parse_limit rest) rows in
        Ok
          (List.map
             (fun row ->
               List.map
                 (fun column ->
                   let index = column_index column in
                   if index >= 0 && index < Array.length row then row.(index)
                   else None)
                 columns)
             rows)
      end
      else Error (Sqlite_error ("stub: unrecognized query: " ^ rest))

let query_one store columns rest =
  match query store columns rest with
  | Error _ as error -> error
  | Ok rows -> Ok (match rows with row :: _ -> Some row | [] -> None)

(* --- transaction: snapshot/rollback mirror of the real
   BEGIN IMMEDIATE / COMMIT / ROLLBACK shape (lib/sqlite_store.ml
   transaction). A failed COMMIT rolls the snapshot back in this
   model; the real store leaves that state to SQLite. --- *)

let snapshot store =
  ( List.map Array.copy store.rows,
    store.refs )

let restore store (rows, refs) =
  store.rows <- rows;
  store.refs <- refs

let transaction store f =
  if store.in_transaction then begin
    note store "txn: nested";
    Ok (f ())
  end
  else begin
    note store "txn: begin";
    match store.fail_begin with
    | Some message ->
        store.fail_begin <- None;
        Error (Sqlite_error message)
    | None ->
        let snap = snapshot store in
        store.in_transaction <- true;
        match f () with
        | result ->
            store.in_transaction <- false;
            note store "txn: commit";
            (match store.fail_commit with
            | Some message ->
                store.fail_commit <- None;
                restore store snap;
                Error (Sqlite_error message)
            | None -> Ok result)
        | exception exn ->
            store.in_transaction <- false;
            note store "txn: rollback";
            restore store snap;
            raise exn
  end

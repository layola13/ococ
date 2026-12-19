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

type t = {
  path : string;
  table : (string, string) Hashtbl.t;
  machine : (string, string option) Hashtbl.t;
  mutable account_state : (string option * string option) option;
  mutable calls : int;
}

let make path =
  {
    path;
    table = Hashtbl.create 16;
    machine = Hashtbl.create 16;
    account_state = None;
    calls = 0;
  }

let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"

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
  | _ -> Ok []

let query_one store _columns rest =
  store.calls <- store.calls + 1;
  if starts_with "FROM account_state" rest then
    match store.account_state with
    | Some (account, org) -> Ok (Some [ account; org ])
    | None -> Ok None
  else
  match literals rest with
  | key :: _ -> (
      match Hashtbl.find_opt store.table key with
      | Some value -> Ok (Some [ Some value ])
      | None -> Ok (Some [ None ]))
  | [] -> Ok None

let query store _columns rest =
  store.calls <- store.calls + 1;
  if starts_with "FROM machine" rest then
    Ok
      (Hashtbl.fold
         (fun name key acc -> [ Some name; key ] :: acc)
         store.machine [])
  else Ok []

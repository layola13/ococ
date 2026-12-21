(* Face for Sqlite_store: token+path handle, the error type with
   error_to_string and the SQL literal encoding verbatim from
   lib/sqlite_store.ml, and scripted exec/query outcomes with
   call logs (the real store lands with the persistence stage).
   exec returns the scripted error or Ok []; query returns the
   scripted rows or the scripted error. *)

type t = { token : int; path : string }

type asset_row = { asset_id : string }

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

let exec_log : string list ref = ref []
let exec_error : error option ref = ref None

let exec _store script =
  exec_log := !exec_log @ [ script ];
  match !exec_error with None -> Ok [] | Some e -> Error e

let query_log : (string list * string) list ref = ref []
let query_rows : string option list list ref = ref []
let query_error : error option ref = ref None

let query _store columns rest =
  query_log := !query_log @ [ (columns, rest) ];
  match !query_error with Some e -> Error e | None -> Ok !query_rows

(* Scripted credential service (Stage E): credential_all returns
   the scripted entries or the scripted error; credential_create
   appends an entry with a scripted id, label defaulting to
   "default" and active true (the store's activate default),
   or returns the scripted error. Mirrored in SLA. *)

let cred_entries : Credential.entry list ref = ref []
let cred_error : error option ref = ref None
let cred_log : string list ref = ref []

let credential_all _store =
  cred_log := !cred_log @ [ "all" ];
  match !cred_error with Some e -> Error e | None -> Ok !cred_entries

let credential_create _store ?label ~integration_id value =
  cred_log :=
    !cred_log
    @ [
        "create " ^ integration_id ^ " "
        ^ (match label with None -> "-" | Some l -> l)
        ^ " " ^ Json.to_string (Credential.value_to_json value);
      ];
  match !cred_error with
  | Some e -> Error e
  | None ->
      let entry : Credential.entry =
        {
          id = Credential.create_id ();
          integration_id;
          label = Option.value label ~default:"default";
          active = true;
          value;
        }
      in
      cred_entries := !cred_entries @ [ entry ];
      Ok entry

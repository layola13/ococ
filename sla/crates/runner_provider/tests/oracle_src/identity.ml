(* oracle_src identity.ml  *)
type token_kind = Access | Id

type oidc = {
  name : string;
  issuer : string;
  client_id : string;
  client_secret : string option;
  scope : string option;
  token : token_kind option;
  callback_port : int option;
  redirect_uri : string option;
}

type command = { command_name : string; argv : string list }

type info = Oidc of oidc | Command of command

type error =
  | Not_found of string
  | Sign_in_required of {
      identity : string;
      name : string;
      reason : string option;
    }
  | Token_error of { identity : string; name : string; detail : string }

let error_message = function
  | Not_found identity ->
      Printf.sprintf
        "Identity \"%s\" isn't defined. Add it to \"identities\" in your \
         config."
        identity
  | Sign_in_required { name; reason; _ } ->
      Printf.sprintf "%sSign in to %s in /connect."
        (match reason with Some reason -> reason ^ ". " | None -> "")
        name
  | Token_error { name; detail; _ } ->
      Printf.sprintf "Could not get a token for %s: %s" name detail

(* --- header placeholders --- *)

(* The identities header values reference as {identity:<id>}. *)

let referenced headers =
  let found = ref [] in
  let scan value =
    let n = String.length value in
    let rec loop i =
      if i + 11 <= n && String.sub value i 10 = "{identity:" then
        match String.index_from_opt value (i + 10) '}' with
        | Some close when close > i + 10 ->
            let id = String.sub value (i + 10) (close - i - 10) in
            if not (List.mem id !found) then found := id :: !found;
            loop (close + 1)
        | _ -> loop (i + 1)
      else if i < n then loop (i + 1)
    in
    loop 0
  in
  List.iter (fun (_, value) -> scan value) headers;
  List.rev !found

let fill_value tokens value =
  let buf = Buffer.create (String.length value) in
  let n = String.length value in
  let rec loop i =
    if i < n then
      if i + 11 <= n && String.sub value i 10 = "{identity:" then
        match String.index_from_opt value (i + 10) '}' with
        | Some close when close > i + 10 ->
            let id = String.sub value (i + 10) (close - i - 10) in
            Buffer.add_string buf
              (Option.value ~default:"" (List.assoc_opt id tokens));
            loop (close + 1)
        | _ ->
            Buffer.add_char buf value.[i];
            loop (i + 1)
      else begin
        Buffer.add_char buf value.[i];
        loop (i + 1)
      end
  in
  loop 0;
  Buffer.contents buf

(* Sends token as the bearer token, replacing any Authorization
   header in headers. *)

let bearer headers token =
  List.filter
    (fun (key, _) -> String.lowercase_ascii key <> "authorization")
    headers
  @ [ ("Authorization", "Bearer " ^ token) ]

(* What a request to a provider that names identity sends. *)

let request_headers ~identity ~token ~headers ~filled =
  if List.mem identity (referenced headers) then filled
  else bearer filled token

(* --- credential ownership --- *)

type service = {
  get : string -> info option;
  token : string -> (string, error) result;
  headers :
    (string * string) list option -> ((string * string) list option, error) result;
}

(* credentials: latest saved credential for an integration id.
   save: persist a renewed/invalidated credential value. *)

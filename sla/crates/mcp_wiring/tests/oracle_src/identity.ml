(* Oracle face for Identity: verbatim types/errors from lib/identity.ml. *)

let integration_id id = "identity:" ^ id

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

let name_of = function
  | Oidc identity -> identity.name
  | Command identity -> identity.command_name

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

type service = {
  get : string -> info option;
  token : string -> (string, error) result;
  headers :
    (string * string) list option -> ((string * string) list option, error) result;
}


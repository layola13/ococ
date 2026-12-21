(* oracle_src oauth_exec.ml  *)
type http_request = {
  meth : string;
  url : string;
  headers : (string * string) list;
  body : string;
}

type http_response = {
  status : int;
  headers : (string * string) list;
  body : string;
}

type env = {
  transport : http_request -> (http_response, string) result;
  user_agent : string;
  now_ms : unit -> int;
  sleep_ms : int -> unit;
  getenv : string -> string option;
  (* Persist a settled credential (Integration settle). *)
  save :
    integration_id:string ->
    label:string option ->
    Credential.value ->
    (unit, string) result;
  (* Plugin storage (chatgpt host id / expired clients, google
     reconsent flag). *)
  storage_get : string -> Json.t option;
  storage_set : string -> Json.t -> unit;
  (* Active stored credential, for chatgpt reconnect detection. *)
  active_credential : string -> Credential.value option;
  (* Command argv for a command method, from the integration list. *)
  command_of : integration_id:string -> method_id:string -> string list option;
  (* Configured LiteLLM baseURL (settings), if any. *)
  litellm_base_url : string option;
}

(* Scripted host surface: resolve result injected by the test main. *)
let script : (Credential.value option, Oauth_refresh.error) result ref =
  ref (Ok None)

let resolve_credential _env _store ?lock_dir:_ ~id:_ () = !script

(* Oracle stub: Mcp server_config subset identity_wire
   touches; remote fields url/oauth/identity verbatim
   shapes from lib/mcp.ml:81-106, local opaque. *)
type oauth = {
  client_id : string option;
  client_secret : string option;
  scope : string option;
  callback_port : int option;
  redirect_uri : string option;
  auth_server_metadata_url : string option;
}

type oauth_setting = Oauth_default | Oauth_disabled | Oauth_config of oauth

type local = { command : string list }

type remote = {
  url : string;
  oauth : oauth_setting;
  identity : string option;
}

type server_config = Local of local | Remote of remote

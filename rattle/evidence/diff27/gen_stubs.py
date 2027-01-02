#!/usr/bin/env python3
# Generate oracle dependency stubs for slice 27 by verbatim
# extraction from cat-sla/lib (frozen oracle). Full modules
# identity/config/auth_login/connect/mcp/mcp_wiring are not
# ported yet; only the subsets identity_wire/config_update/
# tui_util segment touch are extracted, plus deterministic
# fakes where the real function is host IO (create_service,
# Global_paths.current).
import pathlib

here = pathlib.Path(__file__).resolve().parent
lib = here.parent.parent / "cat-sla" / "lib"


def lines(name, a, b):
    ls = (lib / name).read_text().splitlines()
    return "\n".join(ls[a - 1:b]) + "\n"


def write(name, text):
    (here / name).write_text(text)
    print("wrote", name)


write("config.ml", """(* Oracle stub: Config subset identity_wire touches
   (provider name/identity, t identities/providers),
   field shapes verbatim from lib/config.ml:42-95. *)
type provider = { name : string option; identity : string option }

type t = {
  providers : (string * provider) list option;
  identities : (string * Json.t) list option;
}
""")

write("credential.ml",
      "(* Oracle stub: Credential value/entry/method_name subset,\n"
      "   verbatim lib/credential.ml:9-28 + 49-52. *)\n"
      + lines("credential.ml", 9, 28) + lines("credential.ml", 49, 52))

write("auth_models.ml",
      "(* Oracle stub: Auth_models status/connection/shared_group\n"
      "   types, verbatim lib/auth_models.ml:8-42. *)\n"
      + lines("auth_models.ml", 8, 42))

write("auth_login.ml",
      "(* Oracle stub: Auth_login form_field/method_ types,\n"
      "   verbatim lib/auth_login.ml:11-78. *)\n"
      + lines("auth_login.ml", 11, 78))

write("connect.ml",
      "(* Oracle stub: Connect status/integration types,\n"
      "   verbatim lib/connect.ml:25-34. *)\n"
      + lines("connect.ml", 25, 34))

write("oauth_exec.ml",
      "(* Oracle stub: Oauth_exec.base64url_decode subset,\n"
      "   verbatim lib/oauth_exec.ml:206-230. *)\n"
      + lines("oauth_exec.ml", 206, 230))

identity = """(* Oracle stub: Identity subsets identity_wire touches,
   verbatim extracts from lib/identity.ml: method_id/
   integration_id (17-19), token_kind/oidc/command/info/
   name_of (30-49), string_field/info_of_json (53-111),
   error/error_message (142-156), referenced/fill_value/
   bearer_headers/request_headers (158-211), ownership
   strip/metadata_string/owns/rejected (215-268 minus
   invalidated), claims/sign_in/sign_in_status/
   sign_in_label (276-368), service type (1070-1075).
   create_service is a deterministic fake (real one is the
   token service, host IO): token/headers encode the
   identities it was fed and consult credentials/save so
   the wiring is observable. *)
"""
identity += lines("identity.ml", 15, 19)
identity += lines("identity.ml", 30, 49)
identity += lines("identity.ml", 53, 111)
identity += lines("identity.ml", 133, 153)
identity += lines("identity.ml", 158, 211)
identity += lines("identity.ml", 215, 241)   # strip/metadata/owns
identity += lines("identity.ml", 261, 265)   # rejected
identity += lines("identity.ml", 268, 365)   # claims..sign_in_label
identity += lines("identity.ml", 1070, 1075)  # service type
identity += """
let create_service env ~identities ~credentials ~save =
  let _ = env in
  {
    get = (fun id -> List.assoc_opt id identities);
    token =
      (fun id ->
        match List.assoc_opt id identities with
        | None -> Error (Not_found id)
        | Some info ->
            let saved = credentials (integration_id id) in
            save (integration_id id)
              (Credential.Key { key = "renewed:" ^ id; metadata = None });
            Ok
              ("tok:" ^ id ^ ":" ^ name_of info ^ ":"
              ^ (match saved with
                 | Some _ -> "saved"
                 | None -> "none")));
    headers =
      (fun headers ->
        match headers with
        | None -> Ok None
        | Some headers ->
            Ok
              (Some
                 (List.map
                    (fun (k, v) -> (k, fill_value [ ("idp", "FILLED") ] v))
                    headers)));
  }
"""
write("identity.ml", identity)

write("mcp.ml", """(* Oracle stub: Mcp server_config subset identity_wire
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
""")

wiring = """(* Oracle stub: Mcp_wiring sha1_hex/integration_id/
   oauth_capable/server_integration_id subsets, verbatim
   lib/mcp_wiring.ml:45-126 and 127-153. *)
"""
wiring += lines("mcp_wiring.ml", 45, 153)
write("mcp_wiring.ml", wiring)

write("global_paths.ml",
      """(* Oracle stub: Global_paths t/config/mkdir_p/current
   subset config_update touches. mkdir_p verbatim
   lib/global_paths.ml:64-73; current is a fake reading
   XHJ27_CONFIG (real current is of_env Sys.getenv_opt). *)
type t = { config : string }

"""
      + lines("global_paths.ml", 64, 73)
      + """
let current () =
  {
    config =
      Option.value (Sys.getenv_opt "XHJ27_CONFIG")
        ~default:"/tmp/xhj_rattle27_cfg";
  }
""")

write("config_discovery.ml",
      "(* Oracle stub: Config_discovery.names verbatim\n"
      "   lib/config_discovery.ml:4. *)\n"
      + lines("config_discovery.ml", 4, 4))

# tui_util: diff18 graphemes extract + string helpers
# (50-99) + width/ansi/locale/truncate/wrap/path segment
# (937-1656), all verbatim from lib/tui_util.ml.
diff18 = (here.parent / "diff18" / "tui_util.ml").read_text()
# strip diff18 header comment (first 7 lines)
body = "\n".join(diff18.splitlines()[7:]) + "\n"
tui = """(* Oracle stub: Tui_util graphemes extract (diff18, verbatim
   lib/tui_util.ml 101-167/247-259/261-930) plus string
   helpers (50-99) and the width/ansi/locale/truncate/
   wrap/path segment (937-1656), verbatim. Full module
   needs Notty, absent here; timing_log/clamp/utf8 helpers
   and 1657-2291 are not in this slice. *)
"""
tui += lines("tui_util.ml", 50, 88)
tui += body
tui += lines("tui_util.ml", 937, 1656)
write("tui_util.ml", tui)

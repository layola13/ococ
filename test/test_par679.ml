(* par679: dialogs/connect/model rescan vs opencode v2.6.6
   (dialogs/integration select_method carries the choice itself
   -- cli-rs row index, TS onSelect closure -- so no method id
   spelling can make two picker rows collide; plugin/provider/
   opencode.ts console device/refresh/revoke requests and
   metadata; auth list.ts padEnd/String.length count UTF-16
   code units).

   Gaps fixed:
   - The connect method picker's occurrence encoding collided
     when a method id was itself spelled like a suffixed repeat
     ("key\n1" beside a repeated "key"): both rows carried
     "<integration>\nkey\n1" and the later row opened the
     earlier method, in the picker and again in the executor
     action id. Assigned row values now bump past any other
     choice's plain spelling, and decoding matches the assigned
     values before the plain/occurrence reading.
   - auth list padded the name/source columns by UTF-8 bytes;
     a non-ASCII integration name or account label now pads by
     UTF-16 units like list.ts.

   The rest pins edges no earlier par test names directly:
   console request builders/metadata/label/refresh/sso wording,
   method title/value/open dispatch for every method kind,
   auth format/models duplicates. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par679: " ^ name)

let oauth id label = Auth_login.OAuth_method { id; label; form = None }
let key label = Auth_login.Key_method { label; form = None }

let integration methods =
  Connect.integration ~id:"acme" ~name:"Acme" ~methods ~connections:[] ()

let dialog_values choices =
  let dialog =
    Connect.method_dialog ~new_designs:true (integration []) choices
  in
  List.map (fun (item : Tui_dialog.item) -> item.value) dialog.options

let is_key label = function
  | Some { Connect.method_ = Auth_login.Key_method { label = found; _ }; _ }
    ->
      found = label
  | _ -> false

let is_oauth id = function
  | Some
      { Connect.method_ = Auth_login.OAuth_method { id = found; _ }; _ } ->
      found = id
  | _ -> false

(* --- a method id spelled like a suffixed repeat --- *)

let () =
  let choices =
    Connect.choices
      [ integration [ oauth "key\n1" "Browser"; oauth "key" "Other"; key (Some "Work key") ] ]
  in
  check "picker rows stay distinct"
    (dialog_values choices
     = [ "acme\nkey\n1"; "acme\nkey"; "acme\nkey\n2" ]);
  check "plain-spelled row opens its own oauth"
    (is_oauth "key\n1"
       (Connect.choice_of_method_dialog_value choices "acme\nkey\n1"));
  check "repeated key row opens the key method"
    (is_key (Some "Work key")
       (Connect.choice_of_method_dialog_value choices "acme\nkey\n2"));
  let key_choice = List.nth choices 2 in
  check "executor action id bumps past the plain spelling"
    (Connect.method_action_id choices key_choice = "key\n2");
  check "action id resolves to the key choice and wire id"
    (match Connect.choice_of_method_action_id choices "key\n2" with
     | "key", choice -> is_key (Some "Work key") choice
     | _ -> false);
  check "plain action id keeps its wire id"
    (match Connect.choice_of_method_action_id choices "key\n1" with
     | "key\n1", choice -> is_oauth "key\n1" choice
     | _ -> false)

(* The collision the other way round: the suffixed repeat is
   assigned before the plain spelling it would shadow. *)
let () =
  let choices =
    Connect.choices
      [
        integration
          [ key (Some "First"); key (Some "Second"); oauth "key\n1" "Browser" ];
      ]
  in
  (* choices sort the oauth row first, then the two key rows *)
  check "later plain spelling is not shadowed"
    (dialog_values choices
     = [ "acme\nkey\n1"; "acme\nkey"; "acme\nkey\n2" ]);
  check "second key row still opens the second key"
    (is_key (Some "Second")
       (Connect.choice_of_method_dialog_value choices "acme\nkey\n2"));
  check "oauth row opens the oauth method"
    (is_oauth "key\n1"
       (Connect.choice_of_method_dialog_value choices "acme\nkey\n1"))

(* Structurally identical rows still carry distinct values. *)
let () =
  let choices =
    Connect.choices [ integration [ key (Some "Same"); key (Some "Same") ] ]
  in
  check "identical rows distinct"
    (dialog_values choices = [ "acme\nkey"; "acme\nkey\n1" ])

(* A stale value no current choice was assigned keeps the old
   plain/occurrence reading. *)
let () =
  let choices =
    Connect.choices [ integration [ oauth "run" "Browser"; key None ] ]
  in
  check "stale suffixed value reads by occurrence"
    (is_key None
       (Connect.choice_of_method_dialog_value choices "acme\nkey"));
  check "unknown value resolves to nothing"
    (Connect.choice_of_method_dialog_value choices "acme\ngone" = None);
  check "unknown action id keeps its base"
    (Connect.choice_of_method_action_id choices "gone\n3" = ("gone", None))

(* --- method title / value / open dispatch, every kind --- *)

let () =
  let command =
    Auth_login.Command_method
      { id = "run"; label = "Run it"; command = [ "true" ] }
  in
  let external_ =
    Auth_login.External_method { id = "ext"; label = "External"; form = None }
  in
  let env = Auth_login.Env_method { names = [ "ACME_KEY" ] } in
  check "key title defaults"
    (Connect.method_title (key None) = "API key"
    && Connect.method_title (key (Some "Work")) = "Work");
  check "label titles"
    (Connect.method_title (oauth "b" "Browser") = "Browser"
    && Connect.method_title command = "Run it"
    && Connect.method_title external_ = "External"
    && Connect.method_title env = "env");
  check "method values"
    (Connect.method_value (key None) = "key"
    && Connect.method_value (oauth "b" "Browser") = "b"
    && Connect.method_value command = "run"
    && Connect.method_value external_ = "ext"
    && Connect.method_value env = "env");
  check "select title" (Connect.select_method_title "Acme" = "Connect Acme");
  let choice method_ = { Connect.integration = integration []; method_ } in
  check "open dispatch"
    (match
       ( Connect.open_action (choice (key None)),
         Connect.open_action (choice (oauth "b" "Browser")),
         Connect.open_action (choice command),
         Connect.open_action (choice external_),
         Connect.open_action (choice env) )
     with
     | ( Connect.Open_key _,
         Connect.Open_oauth _,
         Connect.Open_command _,
         Connect.Open_external _,
         Connect.Open_key _ ) ->
         true
     | _ -> false)

(* --- console device / refresh / revoke requests --- *)

let () =
  let server = "https://opencode.ai/console" in
  check "device token request"
    (Connect.console_device_token_request ~server ~device_code:"dc"
     = ( server ^ "/auth/device/token",
         Json.Object
           [
             ( "grant_type",
               Json.String "urn:ietf:params:oauth:grant-type:device_code" );
             ("device_code", Json.String "dc");
             ("client_id", Json.String "opencode-cli");
           ] ));
  check "refresh request"
    (Connect.console_refresh_request ~server ~refresh:"rt"
     = ( server ^ "/auth/device/token",
         Json.Object
           [
             ("grant_type", Json.String "refresh_token");
             ("refresh_token", Json.String "rt");
             ("client_id", Json.String "opencode-cli");
           ] ));
  check "revoke request"
    (Connect.console_revoke_request ~server ~refresh:"rt"
     = ( server ^ "/auth/oauth/revoke",
         [
           ("token", "rt");
           ("token_type_hint", "refresh_token");
           ("client_id", "opencode-cli");
         ] ));
  check "console urls"
    (Connect.console_config_url ~server = server ^ "/api/v2/config"
    && Connect.console_user_url ~server = server ^ "/api/user"
    && Connect.console_orgs_url ~server = server ^ "/api/orgs")

(* --- console credential metadata / label / refresh --- *)

let () =
  let personal =
    Connect.console_credential_metadata ~server:"s" ~account_id:"a"
      ~email:"e" ~org:None
  in
  check "personal metadata"
    (personal
     = [
         ("server", Json.String "s");
         ("accountID", Json.String "a");
         ("email", Json.String "e");
       ]);
  check "personal label is none" (Connect.console_label personal = None);
  let org =
    Connect.console_credential_metadata ~server:"s" ~account_id:"a"
      ~email:"e" ~org:(Some ("org1", "Acme Inc"))
  in
  check "org metadata appends org fields"
    (org
     = personal
       @ [ ("orgID", Json.String "org1"); ("orgName", Json.String "Acme Inc") ]);
  check "org label is the org name"
    (Connect.console_label org = Some "Acme Inc");
  check "non-string org name labels none"
    (Connect.console_label [ ("orgName", Json.Number "3") ] = None);
  check "refresh without org keeps metadata"
    (Connect.console_refresh_metadata ~metadata:org ~org_id:None = org);
  check "refresh same org keeps its name"
    (Connect.console_refresh_metadata ~metadata:org ~org_id:(Some "org1")
     = org);
  check "refresh new org names itself by id, at the end"
    (Connect.console_refresh_metadata ~metadata:org ~org_id:(Some "org2")
     = personal
       @ [ ("orgID", Json.String "org2"); ("orgName", Json.String "org2") ]);
  check "refresh onto personal metadata appends org"
    (Connect.console_refresh_metadata ~metadata:personal
       ~org_id:(Some "org1")
     = personal
       @ [ ("orgID", Json.String "org1"); ("orgName", Json.String "org1") ])

(* --- console sso wording --- *)

let () =
  check "sso message with org"
    (Connect.console_sso_message (Some "Acme Inc")
     = "Sign in with SSO again to use Acme Inc");
  check "sso message without org"
    (Connect.console_sso_message None
     = "Sign in with SSO again to use your OpenCode Console organization")

(* --- auth list pads by UTF-16 units, models keep duplicates --- *)

let () =
  let credential label =
    Auth_models.Credential_connection
      {
        id = "cred";
        label;
        method_name = "key";
        status = None;
        identity = None;
      }
  in
  let integrations : Auth_models.integration list =
    [
      { id = "a"; name = "A"; connections = [ credential "x" ] };
      {
        id = "cafe";
        name = "caf\xc3\xa9";
        connections = [ credential "\xe4\xb8\xad\xe6\x96\x87" ];
      };
    ]
  in
  (* name column: max UTF-16 length 4 ("cafe" with e-acute) + 2;
     source column 28 units *)
  check "auth list unicode padding"
    (Auth_models.auth_list_output ~format:Auth_models.Default integrations
     = "A     x" ^ String.make 27 ' ' ^ "stored\n" ^ "caf\xc3\xa9  "
       ^ "\xe4\xb8\xad\xe6\x96\x87" ^ String.make 26 ' ' ^ "stored\n");
  check "auth format words"
    (Auth_models.format_of_string "default" = Ok Auth_models.Default
    && Auth_models.format_of_string "json" = Ok Auth_models.Json
    && Result.is_error (Auth_models.format_of_string "JSON"));
  check "models output keeps duplicates"
    (Auth_models.models_output
       [
         { Auth_models.provider_id = "p"; id = "m" };
         { Auth_models.provider_id = "p"; id = "m" };
       ]
     = "p/m\np/m\n")

let () = print_endline "test_par679 ok"

(* par711: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run, reference tree untouched).

   Gap fixed (models command over a server's rows):
   cli-rs commands/models.rs maps every row through text() --
   a string field as itself, a missing/null field as
   "undefined", any other value as its JSON text -- and prints
   "<providerID>/<id>" for all of them (handlers/models.ts
   template does the same for missing fields). ococ's explicit
   --server branch filter_map-dropped any row whose providerID
   or id was not a string, so a malformed/newer-server row
   vanished instead of printing. Auth_models.models_output_of_json
   now renders every row; the serde value spelling it needs is
   Auth_models.serde_value_text, shared with auth_login's
   unknown form-answer text (moved, unchanged).

   Rescanned without a further provable gap: tui
   component/{dialog-model,dialog-model-free,dialog-integration,
   dialog-variant,model-options,use-connected}.tsx,
   util/connected-provider.ts, model-preference.ts,
   context/local.tsx model cycle/favorite/variant, ui/
   {dialog,dialog-select,dialog-prompt}.tsx + select-controller,
   config/keybind.ts dialog/model/provider defaults, cli-rs
   commands/{auth,models}.rs, cli handlers/{models,auth/list}.ts.
   Pins below lock the connect/model behaviors read there. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par711: " ^ name)

let parse text =
  match Json.parse text with Ok json -> json | Error _ -> failwith text

let rows text =
  match parse text with Json.Array rows -> rows | _ -> failwith text

(* --- models_output_of_json: every row prints --- *)

let () =
  check "empty rows silent" (Auth_models.models_output_of_json [] = "");
  check "plain rows sorted, duplicates kept"
    (Auth_models.models_output_of_json
       (rows
          {|[{"providerID":"b","id":"m2"},{"providerID":"a","id":"m1"},{"providerID":"b","id":"m2"}]|})
     = "a/m1\nb/m2\nb/m2\n");
  check "missing fields undefined"
    (Auth_models.models_output_of_json (rows {|[{"providerID":"a"},{}]|})
     = "a/undefined\nundefined/undefined\n");
  check "null fields undefined"
    (Auth_models.models_output_of_json
       (rows {|[{"providerID":null,"id":null}]|})
     = "undefined/undefined\n");
  check "non-object rows undefined"
    (Auth_models.models_output_of_json (rows {|["x",5,null,["a"]]|})
     = "undefined/undefined\nundefined/undefined\nundefined/undefined\n\
        undefined/undefined\n");
  check "number and bool fields as JSON text"
    (Auth_models.models_output_of_json
       (rows {|[{"providerID":5,"id":true},{"providerID":1.0,"id":1e2}]|})
     = "1.0/100.0\n5/true\n");
  check "object and array fields as compact JSON"
    (Auth_models.models_output_of_json
       (rows {|[{"providerID":{"a":1},"id":["x",2]}]|})
     = {|{"a":1}/["x",2]|} ^ "\n");
  check "repeated key keeps last value"
    (Auth_models.models_output_of_json
       (rows {|[{"providerID":"first","providerID":"last","id":"m"}]|})
     = "last/m\n");
  check "string fields as themselves, slashes kept"
    (Auth_models.models_output_of_json
       (rows {|[{"providerID":"a/b","id":"c/d"}]|})
     = "a/b/c/d\n")

(* --- serde_value_text spelling (shared with auth form answers) --- *)

let () =
  let text json = Auth_models.serde_value_text (parse json) in
  check "serde int" (text "5" = "5");
  check "serde float keeps fraction" (text "1.0" = "1.0");
  check "serde exponent float" (text "1e2" = "100.0");
  check "serde negative zero" (text "-0" = "-0.0");
  check "serde u64 max" (text "18446744073709551615" = "18446744073709551615");
  check "serde string quoted" (text {|"a"|} = {|"a"|});
  check "serde null" (text "null" = "null");
  check "auth unknown text is the same spelling"
    (Auth_login.unknown_when_text (parse {|{"a":[1.0]}|}) = {|{"a":[1.0]}|})

(* --- pins: connect list (dialog-integration.tsx) --- *)

let integration ?metadata_source ?(methods = []) ?(connections = []) id name =
  Connect.integration ?metadata_source ~id ~name ~methods ~connections ()

let key_method =
  Auth_login.Key_method { label = None; form = None }

let () =
  (* integrationOptions: opencode-go hidden until a Go credential
     is saved; claude-agent hidden under anthropic when present;
     priority then name then id *)
  let list =
    [
      integration "mistral" "Mistral" ~methods:[ key_method ];
      integration "opencode-go" "OpenCode Go" ~methods:[ key_method ];
      integration "anthropic" "Anthropic" ~methods:[ key_method ];
      integration "claude-agent" "Claude Agent" ~methods:[ key_method ];
      integration "opencode" "OpenCode" ~methods:[ key_method ];
    ]
  in
  check "connect options order and hiding"
    (List.map (fun (item : Connect.integration) -> item.id) (Connect.options list)
     = [ "opencode"; "anthropic"; "mistral" ]);
  (* connect menu leaves MCP integrations to the MCP dialog *)
  let mcp =
    integration "linear" "Linear" ~metadata_source:"mcp"
      ~methods:[ key_method ]
  in
  check "connect menu hides mcp"
    (List.map
       (fun (item : Connect.integration) -> item.id)
       (Connect.visible (mcp :: list))
     = [ "opencode"; "anthropic"; "mistral" ]);
  check "named integration shows even if mcp"
    (List.map
       (fun (item : Connect.integration) -> item.id)
       (Connect.visible ~integration_id:"linear" (mcp :: list))
     = [ "linear" ]);
  (* a row with no connect method and no credential is disabled
     and reads Environment only; connectionSummary counts *)
  let env_only = integration "envy" "Envy" in
  let row = Connect.row_of [ env_only ] env_only in
  check "env-only row disabled" row.disabled;
  check "env-only description" (row.description = Some "Environment only");
  check "connection summary count"
    (Connect.connection_summary
       [
         Auth_models.Env_connection { name = "A"; status = None };
         Auth_models.Env_connection { name = "B"; status = None };
       ]
     = "2 connections");
  check "connection summary env"
    (Connect.connection_summary
       [ Auth_models.Env_connection { name = "A"; status = None } ]
     = "$A")

(* --- pins: auth login choices (commands/auth.rs) --- *)

let () =
  let login_item ?metadata_source id name =
    {
      Auth_login.id;
      name;
      metadata_source;
      methods = [ key_method ];
      connections = [];
      experimental_status = None;
    }
  in
  let choices =
    Auth_login.login_choices
      [
        login_item "mistral" "Mistral";
        login_item "opencode" "OpenCode";
        login_item ~metadata_source:"mcp" "linear" "Linear";
        login_item "opencode-go" "OpenCode Go";
      ]
  in
  check "login choices mcp first, go hidden, popular before services"
    (List.map
       (fun (choice : Auth_login.choice) -> (choice.value, choice.category))
       choices
     = [ ("linear", "MCP"); ("opencode", "Popular"); ("mistral", "Services") ])

(* --- pins: connected provider + model preference --- *)

let () =
  check "no connection, only opencode models: not connected"
    (not
       (Connect.has_connected_provider ~integrations:[]
          ~provider_ids:[ "opencode" ]
          ~models:[ ("opencode", "active") ]));
  check "config provider model connects"
    (Connect.has_connected_provider ~integrations:[]
       ~provider_ids:[ "custom" ]
       ~models:[ ("custom", "active") ]);
  check "deprecated model does not connect"
    (not
       (Connect.has_connected_provider ~integrations:[]
          ~provider_ids:[ "custom" ]
          ~models:[ ("custom", "deprecated") ]));
  let model provider_id model_id =
    { Model_preference.provider_id; model_id }
  in
  let recent =
    List.fold_left
      (fun acc i -> Model_preference.recent_models (model "p" (string_of_int i)) acc)
      [] (List.init 12 (fun i -> i))
  in
  check "recent capped at 10, newest first"
    (List.length recent = 10
    && (List.hd recent).model_id = "11"
    && (List.nth recent 9).model_id = "2");
  check "favorite toggle on prepends, off removes"
    (Model_preference.favorite_models (model "p" "a")
       [ model "p" "b" ] true
     = [ model "p" "a"; model "p" "b" ]
    && Model_preference.favorite_models (model "p" "a")
         [ model "p" "a"; model "p" "b" ] false
       = [ model "p" "b" ]);
  check "normalize variant default"
    (Model_preference.normalize_variant (Some "default") = None
    && Model_preference.normalize_variant (Some "high") = Some "high"
    && Model_preference.normalize_variant None = None)

let () = print_endline "par711 ok"

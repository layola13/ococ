(* par695: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant}.rs, dialogs/integration/{mod,form}.rs,
   packages/core/src/plugin/provider/{cloudflare-ai-gateway,
   cloudflare-workers-ai,configured,amazon-bedrock,
   google-vertex}.ts; recent test_par687/691.ml checked first,
   so the gateway/Azure preset work is not repeated).

   Gap fixed: the Cloudflare plugins ask the key connect form
   only for the ids config/env do not already name, and for
   nothing under a configured baseURL. The replica always asked
   both gateway fields (accountId + gatewayId) and the Workers
   accountId, collecting values the original would ignore, even
   though Provider_plugins.Cloudflare already carried the pure
   field-drop decision unused by the integration normalize. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par695: " ^ name)

let form id ?(base_url = None) ?(account = None) ?(gateway = None) env =
  Connect.cloudflare_key_form ~integration_id:id ~config_base_url:base_url
    ~config_account_id:account ~config_gateway_id:gateway
    ~getenv:(fun name -> List.assoc_opt name env)

let keys = function
  | None -> []
  | Some fields ->
      List.map (fun (field : Auth_login.form_field) -> field.key) fields

let str value = Some (Json.String value)

let () =
  (* --- AI Gateway: both fields, spelled as the plugin's
     accountIdField / gatewayIdField --- *)
  let fields =
    match form "cloudflare-ai-gateway" [] with
    | Some [ account; gateway ] -> (account, gateway)
    | _ -> failwith "par695: gateway bare form"
  in
  let account, gateway = fields in
  check "gateway account field"
    (account.key = "accountId" && account.field_type = "string"
    && account.title = Some "Enter your Cloudflare Account ID"
    && account.placeholder
       = Some "e.g. 1234567890abcdef1234567890abcdef"
    && account.required && not account.hidden && not account.custom
    && account.default = None && account.pattern = None
    && account.format = None && account.description = None);
  check "gateway gateway field"
    (gateway.key = "gatewayId" && gateway.field_type = "string"
    && gateway.title = Some "Enter your Cloudflare AI Gateway ID"
    && gateway.placeholder = Some "e.g. my-gateway" && gateway.required);
  (* --- each id drops on its own env name (truthy) or any
     configured string, independently --- *)
  check "gateway env account drops account only"
    (keys
       (form "cloudflare-ai-gateway"
          [ ("CLOUDFLARE_ACCOUNT_ID", "acc") ])
     = [ "gatewayId" ]);
  check "gateway env gateway drops gateway only"
    (keys
       (form "cloudflare-ai-gateway"
          [ ("CLOUDFLARE_GATEWAY_ID", "gw") ])
     = [ "accountId" ]);
  check "gateway both env drops the form"
    (form "cloudflare-ai-gateway"
       [ ("CLOUDFLARE_ACCOUNT_ID", "acc"); ("CLOUDFLARE_GATEWAY_ID", "gw") ]
     = None);
  check "gateway config account drops account only"
    (keys (form "cloudflare-ai-gateway" ~account:(str "acc") [])
     = [ "gatewayId" ]);
  check "gateway config gateway drops gateway only"
    (keys (form "cloudflare-ai-gateway" ~gateway:(str "gw") [])
     = [ "accountId" ]);
  check "gateway empty config strings still count (typeof string)"
    (form "cloudflare-ai-gateway" ~account:(str "") ~gateway:(str "") []
     = None);
  check "gateway empty env values are falsy, fields stay"
    (keys
       (form "cloudflare-ai-gateway"
          [ ("CLOUDFLARE_ACCOUNT_ID", ""); ("CLOUDFLARE_GATEWAY_ID", "") ])
     = [ "accountId"; "gatewayId" ]);
  check "gateway non-string config does not drop"
    (keys
       (form "cloudflare-ai-gateway" ~account:(Some (Json.Number "1"))
          ~gateway:(Some Json.Null) [])
     = [ "accountId"; "gatewayId" ]);
  check "gateway non-string config still lets env drop (||)"
    (keys
       (form "cloudflare-ai-gateway" ~account:(Some (Json.Number "1"))
          [ ("CLOUDFLARE_ACCOUNT_ID", "acc") ])
     = [ "gatewayId" ]);
  (* --- a configured baseURL drops everything, any string --- *)
  check "gateway baseURL drops the form"
    (form "cloudflare-ai-gateway" ~base_url:(str "https://gw.example") []
     = None);
  check "gateway empty baseURL string drops the form"
    (form "cloudflare-ai-gateway" ~base_url:(str "") [] = None);
  check "gateway non-string baseURL does not drop"
    (keys
       (form "cloudflare-ai-gateway" ~base_url:(Some (Json.Bool true)) [])
     = [ "accountId"; "gatewayId" ]);
  (* --- Workers AI: the single account field --- *)
  check "workers bare form is the account field"
    (match form "cloudflare-workers-ai" [] with
     | Some [ field ] ->
         field.key = "accountId"
         && field.title = Some "Enter your Cloudflare Account ID"
         && field.placeholder
            = Some "e.g. 1234567890abcdef1234567890abcdef"
         && field.required
     | _ -> false);
  check "workers env account drops the form"
    (form "cloudflare-workers-ai" [ ("CLOUDFLARE_ACCOUNT_ID", "acc") ]
     = None);
  check "workers empty env account keeps the form"
    (keys (form "cloudflare-workers-ai" [ ("CLOUDFLARE_ACCOUNT_ID", "") ])
     = [ "accountId" ]);
  check "workers config account drops the form"
    (form "cloudflare-workers-ai" ~account:(str "acc") [] = None);
  (* resolveAccountId is configured ?? env: an empty configured
     string shadows a set environment, unlike the gateway's || *)
  check "workers empty config account shadows env, form stays"
    (keys
       (form "cloudflare-workers-ai" ~account:(str "")
          [ ("CLOUDFLARE_ACCOUNT_ID", "acc") ])
     = [ "accountId" ]);
  check "workers non-string config falls through to env"
    (form "cloudflare-workers-ai" ~account:(Some (Json.Number "1"))
       [ ("CLOUDFLARE_ACCOUNT_ID", "acc") ]
     = None);
  check "workers non-string config without env keeps the form"
    (keys
       (form "cloudflare-workers-ai" ~account:(Some Json.Null) [])
     = [ "accountId" ]);
  check "workers baseURL drops the form"
    (form "cloudflare-workers-ai" ~base_url:(str "https://w.example") []
     = None);
  check "workers empty baseURL string drops the form"
    (form "cloudflare-workers-ai" ~base_url:(str "") [] = None);
  check "workers gateway id preset does not drop the account form"
    (keys
       (form "cloudflare-workers-ai" ~gateway:(str "gw")
          [ ("CLOUDFLARE_GATEWAY_ID", "gw") ])
     = [ "accountId" ]);
  check "other integrations have no cloudflare form"
    (form "openai" [] = None);
  (* --- the builtin rows still carry the unpreset forms the
     normalize then narrows --- *)
  let builtin = Connect.builtin_integrations ~connections_of:(fun _ -> []) in
  let key_form id =
    let row = List.find (fun item -> item.Connect.id = id) builtin in
    List.find_map
      (function
        | Auth_login.Key_method { form; _ } -> form | _ -> None)
      row.Connect.methods
  in
  check "builtin gateway key form keys"
    (keys (key_form "cloudflare-ai-gateway")
     = [ "accountId"; "gatewayId" ]);
  check "builtin workers key form keys"
    (keys (key_form "cloudflare-workers-ai") = [ "accountId" ])

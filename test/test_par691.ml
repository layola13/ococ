(* par691: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell,usage,usage_model,agent}.rs,
   dialogs/integration/{mod,form}.rs, crates/ui/src/{select,
   form}.rs, crates/tui/src/local.rs,
   crates/local/src/model_pref.rs,
   packages/core/src/plugin/provider/azure.ts +
   util/which.ts; recent test_par675/679/683/687.ml checked
   first).

   Gap fixed: azure.ts registers the Microsoft Entra ID
   external method only when which("az") finds the Azure CLI
   (available), with a resourceName form that drops under the
   same configuredResource preset as the key form (par687).
   The replica deleted the azure-cli method unconditionally
   in the integration-list normalize (a v2.5.1-binary-era
   reading from a machine without az), so /connect never
   offered Entra ID sign-in even with the Azure CLI installed,
   and the external form's own spelling (title "Azure
   resource", the resource pattern, its description) was
   nowhere carried. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par691: " ^ name)

let () =
  (* --- azure.ts available gate: no az, no method --- *)
  check "azure-cli absent without az"
    (Connect.azure_cli_method ~available:false ~preset:false = None);
  check "azure-cli absent without az even when preset"
    (Connect.azure_cli_method ~available:false ~preset:true = None);
  (* --- with az: the external method, form asked --- *)
  let field =
    match Connect.azure_cli_method ~available:true ~preset:false with
    | Some
        (Auth_login.External_method
           { id = "azure-cli"; label = "Microsoft Entra ID (Azure CLI)";
             form = Some [ field ] }) ->
        field
    | _ -> failwith "par691: azure-cli method shape"
  in
  check "azure-cli resource field"
    (field.key = "resourceName" && field.field_type = "string"
    && field.title = Some "Azure resource"
    && field.placeholder = Some "e.g. my-models"
    && field.pattern = Some "^[a-zA-Z0-9][a-zA-Z0-9-]*$"
    && field.description
       = Some
           "Enter the name of your Azure OpenAI or AI Services resource."
    && field.required && not field.hidden && not field.custom
    && field.default = None && field.format = None);
  (* --- configuredResource preset drops the form, method stays --- *)
  check "azure-cli preset drops form only"
    (match Connect.azure_cli_method ~available:true ~preset:true with
     | Some
         (Auth_login.External_method
            { id = "azure-cli";
              label = "Microsoft Entra ID (Azure CLI)"; form = None }) ->
         true
     | _ -> false);
  (* --- the resource pattern gates the answer (ui/form.rs
     validate through the connect form) --- *)
  let validate text =
    Connect.form_validate_value field (Some (Json.String text))
  in
  check "azure resource plain name" (validate "my-models" = None);
  check "azure resource digit start" (validate "9lives" = None);
  check "azure resource single char" (validate "a" = None);
  check "azure resource trailing hyphen" (validate "my-" = None);
  check "azure resource leading hyphen rejected"
    (validate "-my"
     = Some "Must match pattern: ^[a-zA-Z0-9][a-zA-Z0-9-]*$");
  check "azure resource underscore rejected" (validate "my_models" <> None);
  check "azure resource dot rejected" (validate "my.models" <> None);
  check "azure resource space rejected" (validate "my models" <> None);
  check "azure resource empty is required, not pattern"
    (validate "" = Some "Answer required");
  check "azure resource skipped is required"
    (Connect.form_validate_value field None = Some "Answer required");
  (* --- the builtin azure row still carries the method for the
     normalize gate to keep or drop --- *)
  let builtin = Connect.builtin_integrations ~connections_of:(fun _ -> []) in
  let azure = List.find (fun item -> item.Connect.id = "azure") builtin in
  check "builtin azure carries azure-cli external"
    (List.exists
       (function
         | Auth_login.External_method { id = "azure-cli"; _ } -> true
         | _ -> false)
       azure.Connect.methods)

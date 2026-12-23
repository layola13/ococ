(* par667: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,agent,skill,theme_list,settings,usage,mcp,stash,
   go_upsell,open}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/{select,form}.rs, crates/tui/src/local.rs,
   crates/local/src/model_pref.rs; packages/tui/src/component/
   dialog-{model,model-free,variant,agent,integration,
   go-upsell}.tsx, component/model-options.tsx,
   model-preference.ts, util/{form,connected-provider}.ts).

   No provable new gap: the surfaces audited matched, including
   the ones where the TS and cli-rs frontends disagree and an
   earlier line already pinned a side (the gemini-helium preset
   spelling is v2.6.6; the reference tree's gemini-4-hydrogen
   rename is post-tag, par431/par615). Zero lib change; the
   probes below pin connect/form edge behaviour verified along
   the way that no earlier test locked. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par667: " ^ name)

(* --- connect list priority / listed-under / auto-connect
   (dialog-integration.tsx INTEGRATION_PRIORITY, LISTED_UNDER,
   DialogIntegration autoConnect) --- *)

let credential id label : Auth_models.connection =
  Auth_models.Credential_connection
    { id; label; method_name = "key"; status = None; identity = None }

let key_method = Auth_login.Key_method { label = None; form = None }

let integration ~id ~name connections =
  Connect.integration ~id ~name ~methods:[ key_method ] ~connections ()

let () =
  check "integration priority order"
    (Connect.priority
     = [
         ("opencode", 0);
         ("opencode-go", 1);
         ("google-ai-plan", 2);
         ("openai", 3);
         ("anthropic", 4);
         ("claude-agent", 5);
         ("github-copilot", 6);
         ("google", 7);
       ]);
  check "claude-agent listed under anthropic"
    (Connect.listed_under = [ ("claude-agent", "anthropic") ]);
  (* autoConnect: any member's saved credential opens account
     management; an env connection does not count, and with no
     credential at all it goes straight to method selection *)
  let anthropic = integration ~id:"anthropic" ~name:"Anthropic" [] in
  let claude =
    integration ~id:"claude-agent" ~name:"Claude Agent"
      [ credential "c1" "Claude login" ]
  in
  check "member credential manages"
    (Connect.auto_connect_action [ anthropic; claude ] anthropic = `Manage);
  let claude_env =
    integration ~id:"claude-agent" ~name:"Claude Agent"
      [ Auth_models.Env_connection { name = "CLAUDE_KEY"; status = None } ]
  in
  check "env-only member selects method"
    (Connect.auto_connect_action [ anthropic; claude_env ] anthropic
     = `Select_method);
  check "no credential selects method"
    (Connect.auto_connect_action [ anthropic ] anthropic = `Select_method);
  (* manage-accounts delete action hides on the add row only *)
  check "delete hidden on add row" (Connect.delete_hidden ~selected:"add");
  check "delete shown on account row"
    (not (Connect.delete_hidden ~selected:"c1"));
  check "delete shown on empty selection"
    (not (Connect.delete_hidden ~selected:""))

(* --- method occurrence encoding (replica-internal row identity
   for repeated method values; first occurrence stays plain) --- *)

let () =
  check "occurrence zero has no suffix" (Connect.occurrence_suffix 0 = "");
  check "occurrence one suffix" (Connect.occurrence_suffix 1 = "\n1");
  check "plain spelling wins over suffix reading"
    (Connect.split_occurrence [ "a\n1" ] "a\n1" = ("a\n1", 0));
  check "suffixed value splits"
    (Connect.split_occurrence [] "a\n2" = ("a", 2));
  check "zero suffix is not an occurrence"
    (Connect.split_occurrence [] "a\n0" = ("a\n0", 0));
  check "empty suffix is not an occurrence"
    (Connect.split_occurrence [] "a\n" = ("a\n", 0));
  check "non-numeric suffix is not an occurrence"
    (Connect.split_occurrence [] "a\nx" = ("a\nx", 0));
  check "no newline is plain" (Connect.split_occurrence [] "a" = ("a", 0));
  check "nth matching picks the occurrence"
    (Connect.nth_matching (fun n -> n mod 2 = 0) 1 [ 1; 2; 3; 4 ] = Some 4);
  check "nth matching past the end"
    (Connect.nth_matching (fun n -> n mod 2 = 0) 2 [ 1; 2; 3; 4 ] = None);
  check "nth matching negative occurrence"
    (Connect.nth_matching (fun _ -> true) (-1) [ 1; 2 ] = None)

(* --- connect form initial selection / multiselect default
   (util/form.ts formSelected / formInitialValues,
   dialogs/integration/form.rs) --- *)

let () =
  let boolean default =
    Auth_login.form_field ~key:"b" ?default "boolean"
  in
  (* the boolean rows put the default first, so the initial
     selection is always row 0 *)
  check "boolean default false selects first"
    (Connect.form_selected_initial (boolean (Some (Json.Bool false))) = 0);
  check "boolean default true selects first"
    (Connect.form_selected_initial (boolean (Some (Json.Bool true))) = 0);
  check "boolean no default selects first"
    (Connect.form_selected_initial (boolean None) = 0);
  let choice ?(custom = false) default =
    Auth_login.form_field ~key:"s" ~custom
      ~options:[ ("a", "A"); ("b", "B") ]
      ?default "string"
  in
  check "string default selects its row"
    (Connect.form_selected_initial (choice (Some (Json.String "b"))) = 1);
  check "string custom default selects the custom row"
    (Connect.form_selected_initial
       (choice ~custom:true (Some (Json.String "mine")))
     = 2);
  check "string unknown default without custom selects first"
    (Connect.form_selected_initial (choice (Some (Json.String "mine"))) = 0);
  check "string no default selects first"
    (Connect.form_selected_initial (choice None) = 0);
  let multi default =
    Auth_login.form_field ~key:"m"
      ~options:[ ("a", "A"); ("b", "B") ]
      ?default "multiselect"
  in
  check "multiselect default keeps order and duplicates"
    (Connect.form_multi_initial
       (multi
          (Some
             (Json.Array [ Json.String "b"; Json.String "a"; Json.String "b" ])))
     = [ "b"; "a"; "b" ]);
  check "multiselect default drops non-strings"
    (Connect.form_multi_initial
       (multi
          (Some
             (Json.Array
                [ Json.String "a"; Json.Number "1"; Json.Bool true; Json.Null ])))
     = [ "a" ]);
  check "multiselect non-array default is empty"
    (Connect.form_multi_initial (multi (Some (Json.String "a"))) = []);
  check "multiselect no default is empty"
    (Connect.form_multi_initial (multi None) = [])

(* --- connect form number grammar (dialogs/integration/form.rs
   submit_text: Rust f64 parse; hex and underscores do not
   parse, inf/infinity/nan do and then fail validation as
   non-finite) --- *)

let () =
  let parses text expected =
    check ("parse_form_f64 " ^ text)
      (Connect.parse_form_f64 text = Some expected)
  in
  let rejects text =
    check ("parse_form_f64 rejects " ^ text)
      (Connect.parse_form_f64 text = None)
  in
  parses ".5" 0.5;
  parses "5." 5.;
  parses "5.e3" 5000.;
  parses "+1" 1.;
  parses "01" 1.;
  parses "1e+5" 100000.;
  parses "-2.5e-2" (-0.025);
  check "parse_form_f64 inf"
    (Connect.parse_form_f64 "inf" = Some Float.infinity);
  check "parse_form_f64 -Infinity"
    (Connect.parse_form_f64 "-Infinity" = Some Float.neg_infinity);
  check "parse_form_f64 NaN"
    (match Connect.parse_form_f64 "NaN" with
     | Some value -> Float.is_nan value
     | None -> false);
  rejects "";
  rejects "-";
  rejects ".";
  rejects "1e";
  rejects "e3";
  rejects "5.e";
  rejects "0x10";
  rejects "1_000";
  rejects " 1";
  rejects "1 ";
  rejects "1.2.3"

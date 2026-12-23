(* par627: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/{select,fuzzy,form,confirm,alert}.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx).

   Gap fixed: the Go connect form answer kept a repeated field
   key twice. dialogs/go_upsell.rs start_oauth collects the
   device form's defaults into a serde_json Map, so a repeated
   key keeps its first position with its last value (and the
   console server lookup then reads that last value). The
   replica's answer list kept both entries, so the first
   default won every assoc lookup. A later external or
   defaultless field of the same key contributes nothing and
   does not erase the earlier default, as the original's
   filter runs before the collect.

   Probes pin edges the earlier rescans had not locked:
   - a key method's empty label stays empty (only a missing
     label reads "API key"), as does an OAuth method's;
   - the integration row's sign-in status reads a member's
     experimental status when its first connection carries
     none, and a row with no connect choices but saved
     credentials stays enabled for account management while
     its description still reads "Environment only";
   - a variant dialog whose current variant is the empty
     string names it as current and leaves the selection on
     the Default row;
   - two providers sharing one display name form one collapsed
     segment: the hidden older versions of both count into a
     single "+N more" row at the segment's end. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par627: " ^ name)

(* --- Go form answer: repeated keys collect into a map --- *)

let field key field_type default =
  Auth_login.form_field ~key ?default field_type

let () =
  check "repeated key keeps first position, last value"
    (Connect.go_form_answer
       [
         field "server" "string" (Some (Json.String "first"));
         field "org" "string" (Some (Json.String "acme"));
         field "server" "string" (Some (Json.String "second"));
       ]
     = Some
         [
           ("server", Json.String "second");
           ("org", Json.String "acme");
         ]);
  check "later external field does not erase the default"
    (Connect.go_form_answer
       [
         field "server" "string" (Some (Json.String "kept"));
         field "server" "external" (Some (Json.String "gone"));
       ]
     = Some [ ("server", Json.String "kept") ]);
  check "later defaultless field does not erase the default"
    (Connect.go_form_answer
       [
         field "server" "string" (Some (Json.String "kept"));
         field "server" "string" None;
       ]
     = Some [ ("server", Json.String "kept") ]);
  check "unknown field type default still answers"
    (Connect.go_form_answer
       [ field "note" "mystery" (Some (Json.Bool true)) ]
     = Some [ ("note", Json.Bool true) ])

(* --- method labels: empty stays empty --- *)

let () =
  check "key method empty label stays empty"
    (Connect.method_title
       (Auth_login.Key_method { label = Some ""; form = None })
     = "");
  check "key method missing label reads API key"
    (Connect.method_title
       (Auth_login.Key_method { label = None; form = None })
     = "API key");
  check "oauth method empty label stays empty"
    (Connect.method_title
       (Auth_login.OAuth_method { id = "device"; label = ""; form = None })
     = "")

(* --- integration row status and disabled edges --- *)

let integration ?experimental_status ~id ~name ~methods ~connections () =
  Connect.integration ?experimental_status ~id ~name ~methods ~connections ()

let () =
  let status : Auth_models.status =
    { url = None; message = "needs_auth" }
  in
  let env_only =
    integration ~id:"svc" ~name:"Svc" ~methods:[]
      ~connections:
        [
          Auth_models.Env_connection
            { name = "SVC_KEY"; status = None };
        ]
      ~experimental_status:status ()
  in
  let row = Connect.row_of [ env_only ] env_only in
  check "experimental status signs the row out"
    (row.Connect.footer = Some Connect.sign_in_required
     && row.Connect.footer_warning && not row.Connect.gutter_check);
  check "environment only description, row disabled"
    (row.Connect.description = Some Connect.environment_only
     && row.Connect.disabled);
  let saved =
    integration ~id:"svc" ~name:"Svc" ~methods:[]
      ~connections:
        [
          Auth_models.Credential_connection
            {
              id = "cred-1";
              label = "Work";
              method_name = "key";
              status = None;
              identity = None;
            };
        ]
      ()
  in
  let row = Connect.row_of [ saved ] saved in
  check "no choices but credentials: enabled, manages accounts"
    (not row.Connect.disabled && row.Connect.action = `Manage
     && row.Connect.description = Some Connect.environment_only
     && row.Connect.footer = Some "Work" && row.Connect.gutter_check)

(* --- variant current is the empty string --- *)

let () =
  let dialog = Tui_dialogs.variant_dialog ~current:"" [ "low"; "high" ] in
  check "empty current stays named, selection on Default"
    (dialog.Tui_dialog.current = Some ""
     && dialog.Tui_dialog.selected = 0);
  check "picking a variant sets it verbatim"
    (Tui_dialogs.variant_value "" = Some "")

(* --- one display name, one collapsed segment --- *)

let model provider_id model_id name : Tui_dialog.model_entry =
  {
    provider_id;
    provider_name = "Shared";
    model_id;
    name;
    favorite = false;
    free = false;
    detail_text = None;
    recent_rank = None;
    favorite_rank = None;
    family = Some "fam";
    variants = [];
    facts_text = "";
    deprecated = false;
  }

let () =
  let dialog =
    Tui_dialog.model_dialog
      [
        model "alpha" "m2" "Model 2";
        model "alpha" "m1" "Model 1";
        model "beta" "m2" "Model 2";
        model "beta" "m1" "Model 1";
      ]
  in
  let visible =
    Tui_dialog.visible_options dialog
    |> List.map (fun (item : Tui_dialog.item) -> item.title)
  in
  check "shared name counts both providers into one +N more"
    (visible = [ "Model 2"; "Model 2"; "+2 more" ])

let () = print_endline "test_par627 ok"

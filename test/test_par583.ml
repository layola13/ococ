(* par583: dialogs/connect/model rescan vs opencode v2.6.6
   (core model.ts Model.available, server handlers/model.ts
   model.list, tui dialog-model.tsx openAfterSignIn,
   context/local.tsx isModelValid, cli-rs dialogs/model.rs
   show_after_sign_in + Catalog, read as text only).

   Gap fixed: model.list is Model.available -- enabled chat
   models, deprecated ones included; only the picker rows drop
   deprecated models (Catalog / DialogConnectedModels filter),
   while isModelValid, the sign-in preset, the current model's
   label/variants and model_unavailable all read the full list.
   The replica's models_of_catalog dropped every deprecated
   model that was not favorited or recent, so a deprecated
   google-ai-plan/gemini-helium never fired the sign-in preset
   (the picker opened instead), and a session/configured
   deprecated model read unavailable with no variants. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par583: " ^ name)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp" ~color_enabled:false
    session

let catalog_model provider_id id ~name ~status ~released ?(variants = []) () :
    Models_catalog.model_info =
  {
    (Models_catalog.empty_model provider_id id) with
    Models_catalog.name;
    status;
    released;
    variants =
      List.map
        (fun id ->
          { Models_catalog.id; settings = None; headers = None; body = None })
        variants;
    cost =
      [
        {
          Models_catalog.tier_size = None;
          input = 1.;
          output = 1.;
          cache_read = 0.;
          cache_write = 0.;
        };
      ];
  }

let snapshot id name models : Models_catalog.snapshot =
  {
    provider = { (Models_catalog.empty_provider id) with name };
    models;
    environment = [];
  }

let catalog =
  [
    snapshot "google-ai-plan" "Google AI"
      [
        catalog_model "google-ai-plan" "gemini-helium" ~name:"Gemini Helium"
          ~status:"deprecated" ~released:300. ~variants:[ "low"; "high" ] ();
        catalog_model "google-ai-plan" "gemini-live" ~name:"Gemini Live"
          ~status:"active" ~released:200. ();
      ];
    snapshot "ollama" "Ollama"
      [
        catalog_model "ollama" "old-1" ~name:"Old One" ~status:"deprecated"
          ~released:100. ~variants:[ "think" ] ();
      ];
  ]

let models = Tui_wiring.models_of_catalog catalog

let entry provider_id model_id =
  List.find_opt
    (fun (e : Tui_dialog.model_entry) ->
      e.provider_id = provider_id && e.model_id = model_id)
    models

(* --- the full available list keeps deprecated models --- *)

let () =
  check "deprecated preset model listed"
    (match entry "google-ai-plan" "gemini-helium" with
     | Some e -> e.deprecated && e.variants = [ "low"; "high" ]
     | None -> false);
  check "deprecated plain model listed"
    (match entry "ollama" "old-1" with
     | Some e -> e.deprecated && e.name = "Old One"
     | None -> false);
  check "active model listed" (entry "google-ai-plan" "gemini-live" <> None)

(* --- but the picker rows still drop them --- *)

let () =
  let dialog = Tui_dialog.model_dialog ~connected:true models in
  let values =
    List.map
      (fun (item : Tui_dialog.item) -> item.value)
      (Tui_dialog.visible_options dialog)
  in
  check "picker lists only the active model"
    (values = [ "google-ai-plan/gemini-live" ])

(* --- sign-in preset fires on a deprecated helium --- *)

let () =
  let state = Tui_app.create ~width:80 ~height:40 ~models tui in
  let state = Tui_app.open_after_sign_in state "google-ai-plan" in
  check "preset closes the dialog" (state.Tui_app.dialog = None);
  check "preset selects deprecated helium"
    ((Tui_app.tui state).Tui.provider = "google-ai-plan"
    && (Tui_app.tui state).Tui.model = "gemini-helium");
  check "preset sets high" (state.Tui_app.variant_current = Some "high")

(* --- a deprecated current model is valid, with variants --- *)

let () =
  let tui =
    Tui.create ~model:"old-1" ~provider:"ollama" ~directory:"/tmp"
      ~color_enabled:false session
  in
  let state = Tui_app.create ~width:80 ~height:40 ~models tui in
  check "deprecated current is not unavailable"
    (Tui_app.model_unavailable state = None);
  check "deprecated current keeps variants"
    (Tui_app.model_variants_of state "ollama" "old-1" = [ "think" ])

(* --- deprecated alone still does not connect (par579) --- *)

let () =
  let only_deprecated =
    List.filter
      (fun (e : Tui_dialog.model_entry) -> e.deprecated)
      models
  in
  let state = Tui_app.create ~width:80 ~height:40 ~models:only_deprecated tui in
  check "deprecated-only is not connected"
    (not (Tui_app.models_connected state))

let () = print_endline "test_par583 ok"

(* par579: dialogs/connect/model rescan vs opencode v2.6.6
   (tui util/connected-provider.ts hasConnectedProvider,
   component/use-connected.tsx, dialog-model.tsx,
   dialog-model-free.tsx, cli-rs tui local.rs
   has_connected_provider, read as text only).

   Gap fixed: hasConnectedProvider counts a model only when it
   is not deprecated (and its provider is listed, which
   state.models already guarantees).  The model dialog's and
   the prompt warning's connected checks counted any
   non-opencode entry, but a deprecated favorite/recent keeps
   its state.models entry for its Favorites/Recent row, so a
   user whose only non-opencode model was deprecated got the
   connected catalog instead of Free models, no suggested
   provider.connect in the palette, and no connect dialog
   from the prompt model warning.  The sidebar, Tui_util and
   Connect copies of the same predicate already excluded
   deprecated models. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par579: " ^ name)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"" ~provider:"" ~directory:"/tmp" ~color_enabled:false
    session

let model ?(favorite = false) ?favorite_rank ?(free = false)
    ?(deprecated = false) provider_id provider_name model_id name :
    Tui_dialog.model_entry =
  {
    provider_id;
    provider_name;
    model_id;
    name;
    favorite;
    free;
    detail_text = None;
    recent_rank = None;
    favorite_rank;
    family = None;
    variants = [];
    facts_text = "";
    deprecated;
  }

let free_model =
  model ~free:true "opencode" "OpenCode" "free-1" "Free One"

let deprecated_favorite =
  model ~favorite:true ~favorite_rank:0 ~deprecated:true "ollama" "Ollama"
    "old-1" "Old One"

let values dialog =
  List.map
    (fun (item : Tui_dialog.item) -> item.value)
    (Tui_dialog.visible_options dialog)

let models_dialog state =
  match (Tui_app.open_dialog state Tui_app.Models).Tui_app.dialog with
  | Some (Tui_app.Models, dialog) -> dialog
  | _ -> failwith "par579: expected models dialog"

(* --- deprecated-only: not connected, Free models picker --- *)

let () =
  let state =
    Tui_app.create ~width:80 ~height:40
      ~models:[ free_model; deprecated_favorite ] tui
  in
  let dialog = models_dialog state in
  check "deprecated favorite alone opens Free models"
    (dialog.Tui_dialog.title = "Free models");
  check "free picker lists only the free model"
    (values dialog = [ "opencode/free-1" ]);
  (* palette suggests provider.connect while unconnected *)
  let state = Tui_app.open_dialog state Tui_app.Palette in
  (match state.Tui_app.dialog with
   | Some (Tui_app.Palette, dialog) ->
       check "palette suggests connect while deprecated-only"
         (List.mem "suggested:provider.connect" (values dialog))
   | _ -> failwith "par579: expected palette");
  (* prompt model warning opens the connect dialog *)
  let state, action = Tui_app.prompt_model_warning state in
  check "prompt warning returns connect action"
    (action = Tui_app.Connect_prompt_warning);
  check "prompt warning opens connect dialog"
    (match state.Tui_app.dialog with
     | Some (Tui_app.Connect, _) -> true
     | _ -> false)

(* --- an active non-opencode model connects --- *)

let () =
  let active = model "ollama" "Ollama" "live-1" "Live One" in
  let state =
    Tui_app.create ~width:80 ~height:40
      ~models:[ free_model; deprecated_favorite; active ] tui
  in
  let dialog = models_dialog state in
  check "active model opens connected catalog"
    (dialog.Tui_dialog.title = "Select model");
  check "connected catalog lists the active model"
    (List.mem "ollama/live-1" (values dialog));
  let _state, action = Tui_app.prompt_model_warning state in
  check "prompt warning stays closed when connected"
    (action = Tui_app.Continue)

(* --- a connection alone connects, deprecated or not --- *)

let () =
  let integration =
    Connect.integration ~id:"websearch" ~name:"Web Search" ~methods:[]
      ~connections:
        [ Auth_models.Env_connection { name = "SEARCH_KEY"; status = None } ]
      ()
  in
  let state =
    Tui_app.create ~width:80 ~height:40 ~integrations:[ integration ]
      ~models:[ free_model; deprecated_favorite ] tui
  in
  let dialog = models_dialog state in
  check "env connection alone opens connected catalog"
    (dialog.Tui_dialog.title = "Select model")

(* --- paid opencode models alone do not connect --- *)

let () =
  let paid = model "opencode" "OpenCode" "paid-1" "Paid One" in
  let state =
    Tui_app.create ~width:80 ~height:40 ~models:[ free_model; paid ] tui
  in
  let dialog = models_dialog state in
  check "paid opencode alone opens Free models"
    (dialog.Tui_dialog.title = "Free models");
  check "free picker drops the paid model"
    (values dialog = [ "opencode/free-1" ])

(* --- the shared predicate itself (connected-provider.ts) --- *)

let () =
  check "Connect predicate excludes deprecated"
    (not
       (Connect.has_connected_provider ~integrations:[]
          ~provider_ids:[ "ollama" ]
          ~models:[ ("ollama", "deprecated") ]));
  check "Connect predicate counts active listed model"
    (Connect.has_connected_provider ~integrations:[]
       ~provider_ids:[ "ollama" ] ~models:[ ("ollama", "active") ]);
  check "Connect predicate needs a listed provider"
    (not
       (Connect.has_connected_provider ~integrations:[] ~provider_ids:[]
          ~models:[ ("ollama", "active") ]))

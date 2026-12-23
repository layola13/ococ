(* par635: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/{select,fuzzy,form}.rs, crates/tui/src/local.rs,
   crates/local/src/model_pref.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx).

   Gap fixed: a fresh reopen of the model dialog kept the
   expanded "+N more" groups. dialogs/model.rs build() creates
   the expanded set per dialog build, and both reopen paths go
   through open() -- the connected-state flip in the catalog
   subscription and the discovery timer's provider-less
   integration reopen -- re-applying only the filter. The
   replica carried model_expanded across both, so older
   versions stayed listed in the reopened dialog instead of
   collapsing behind "+N more" again. An in-place refresh
   (set_options / handle.reload()) keeps the set, as the
   serving-provider discovery expiry below pins. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par635: " ^ name)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp" ~color_enabled:false
    session

let model ?(free = false) ?family provider_id provider_name model_id name :
    Tui_dialog.model_entry =
  {
    provider_id;
    provider_name;
    model_id;
    name;
    favorite = false;
    free;
    detail_text = None;
    recent_rank = None;
    favorite_rank = None;
    family;
    variants = [];
    facts_text = "";
    deprecated = false;
  }

let versions =
  [
    model ~family:"fam" "p" "P" "m2" "Model 2";
    model ~family:"fam" "p" "P" "m1" "Model 1";
  ]

let dialog_of state =
  match state.Tui_app.dialog with
  | Some (Tui_app.Models, dialog) -> dialog
  | _ -> failwith "par635: expected models dialog"

let values dialog =
  List.map
    (fun (item : Tui_dialog.item) -> item.value)
    (Tui_dialog.visible_options dialog)

let titles dialog =
  List.map
    (fun (item : Tui_dialog.item) -> item.title)
    (Tui_dialog.visible_options dialog)

let with_expanded state =
  let dialog = dialog_of state in
  {
    state with
    Tui_app.dialog =
      Some
        ( Tui_app.Models,
          { dialog with Tui_dialog.model_expanded = [ "P" ] } );
  }

(* --- discovery expiry, no serving provider: fresh reopen --- *)

let () =
  let state = Tui_app.create ~width:80 ~height:40 ~models:versions tui in
  let state =
    {
      state with
      Tui_app.model_integration = Some "litellm";
      model_discover_until = Some 1000.0;
    }
  in
  let state = Tui_app.open_dialog state Tui_app.Models in
  check "discovering list is empty" (values (dialog_of state) = []);
  let state = with_expanded state in
  let state = Tui_app.tick ~now:2000.0 state in
  let dialog = dialog_of state in
  check "provider-less reopen lists every model"
    (state.Tui_app.model_integration = None
    && List.mem "p/m2" (values dialog));
  check "provider-less reopen collapses the expanded group"
    (dialog.Tui_dialog.model_expanded = []
    && not (List.mem "p/m1" (values dialog))
    && List.mem "+1 more" (titles dialog))

(* --- discovery expiry, serving provider: in-place reload --- *)

let () =
  let state = Tui_app.create ~width:80 ~height:40 ~models:versions tui in
  let state =
    Tui_app.set_provider_integrations state [ ("litellm-gw", "litellm") ]
  in
  let state =
    {
      state with
      Tui_app.model_integration = Some "litellm";
      model_discover_until = Some 1000.0;
    }
  in
  let state = Tui_app.open_dialog state Tui_app.Models in
  let state = with_expanded state in
  let state = Tui_app.tick ~now:2000.0 state in
  let dialog = dialog_of state in
  check "serving provider keeps the integration list"
    (state.Tui_app.model_integration = Some "litellm"
    && values dialog = [] && not dialog.Tui_dialog.empty_spinner);
  check "serving reload keeps the expanded groups"
    (dialog.Tui_dialog.model_expanded = [ "P" ])

(* --- connected flip: fresh reopen collapses again --- *)

let () =
  let free_model =
    model ~free:true "opencode" "OpenCode" "free1" "Free One"
  in
  let state =
    Tui_app.create ~width:80 ~height:40 ~models:[ free_model ] tui
  in
  let state = Tui_app.open_dialog state Tui_app.Models in
  check "signed out shows the free picker"
    (dialog_of state).Tui_dialog.free_models;
  let state = with_expanded state in
  let state = Tui_app.set_models state (free_model :: versions) in
  let state = Tui_app.refresh_model_connect_dialog state in
  let dialog = dialog_of state in
  check "connected flip leaves the free picker"
    (not dialog.Tui_dialog.free_models);
  check "connected flip collapses the expanded group"
    (dialog.Tui_dialog.model_expanded = []
    && List.mem "p/m2" (values dialog)
    && not (List.mem "p/m1" (values dialog))
    && List.mem "+1 more" (titles dialog))

let () = print_endline "par635 ok"

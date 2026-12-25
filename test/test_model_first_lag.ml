open Ocaml_opencode_lib

(* First /models open lag: the dialog refresh is a targeted
   models snapshot (built_at = catalog read time) on its own
   lane, not the full build (git diff/stats/skills). Unit level:
   built_at stamps survive data_of/empty_data and a models
   overlay refresh replaces the model list while preserving
   screens/skills from the base snapshot. *)

let () =
  assert (Tui_wiring.empty_data.built_at = 0.);
  let store = Session_store.create_store () in
  let data =
    Tui_wiring.data_of ~light:true ~built_at:1234.5
      ~directory:"/tmp/proj" ~catalog:[]
      ~agents:(Agent.registry_of (Agent.builtins ~home:"/tmp" ()))
      ~store ()
  in
  assert (data.built_at = 1234.5);
  (* overlay shape used by cli models_data: base snapshot with
     model fields replaced keeps screens/skills/candidates *)
  let base =
    {
      Tui_wiring.empty_data with
      built_at = 100.;
      skills = Tui_dialogs.Loaded [];
    }
  in
  let overlay = { base with built_at = 200.; models = [] } in
  assert (overlay.built_at > base.built_at);
  assert (overlay.screens.Tui_screens.diff_files
          = base.screens.Tui_screens.diff_files);
  (* catalog/plugin models still landing: an empty picker reads
     Loading models\xe2\x80\xa6, not No items available; cached/free rows
     already listed stay listed while loading *)
  let session = Session.create_new ~title:"t" () in
  let tui =
    Tui.create ~model:"big-pickle" ~provider:"opencode"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let state = Tui_app.create ~width:80 ~height:40 ~models:[] tui in
  let state = Tui_app.set_models_loading state true in
  let state = Tui_app.open_dialog state Tui_app.Models in
  (match state.Tui_app.dialog with
   | Some (Tui_app.Models, dialog) ->
       assert (dialog.Tui_dialog.empty_spinner);
       assert (
         Tui_dialog.empty_message dialog = "Loading models\xe2\x80\xa6")
   | _ -> failwith "model_first_lag: expected models dialog");
  let free : Tui_dialog.model_entry =
    {
      provider_id = "opencode";
      provider_name = "OpenCode";
      model_id = "big-pickle";
      name = "Big Pickle";
      favorite = false;
      free = true;
      detail_text = None;
      recent_rank = None;
      favorite_rank = None;
      family = None;
      variants = [];
      facts_text = "";
      deprecated = false;
    }
  in
  let state =
    Tui_app.create ~width:80 ~height:40 ~models:[ free ] tui
    |> fun s -> Tui_app.set_models_loading s true
    |> fun s -> Tui_app.open_dialog s Tui_app.Models
  in
  (match state.Tui_app.dialog with
   | Some (Tui_app.Models, dialog) ->
       assert (
         List.map
           (fun (item : Tui_dialog.item) -> item.value)
           (Tui_dialog.visible_options dialog)
         = [ "opencode/big-pickle" ])
   | _ -> failwith "model_first_lag: expected models dialog");
  print_endline "test_model_first_lag ok"

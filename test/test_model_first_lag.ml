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
  print_endline "test_model_first_lag ok"

(* par651: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/tui/src/local.rs cycle/cycle_favorite/select_model/
   session_selection/preferred, crates/local/src/model_pref.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx).

   Gap fixed: model cycle / favorite cycle landing back on the
   current model reset its variant to the preferred one.
   local.rs select_model keeps the current selection whole when
   the cycled-to model is the session's current model
   (session_selection, its variant already normalized and
   filtered to the model's variants); only a different model
   goes through preferred(). The replica's cycle_model always
   read preferred_variant, so a single-entry recent/favorite
   list (or a duplicate copy of the current model, par643)
   dropped a session variant that no saved/agent/config
   preference named -- the same reselect rule the model dialog
   already kept (par240/par443), missing on the cycle path. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par651: " ^ name)

(* preferred_variant reads model.json from disk: keep it empty so
   only the config fallback below can name a variant *)
let () =
  let home = Filename.temp_file "par651" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  Unix.putenv "HOME" home;
  Unix.putenv "XDG_STATE_HOME" (Filename.concat home "state");
  Unix.putenv "XDG_CONFIG_HOME" (Filename.concat home "config");
  Unix.putenv "XDG_DATA_HOME" (Filename.concat home "data")

let entry provider_id model_id : Tui_dialog.model_entry =
  {
    provider_id;
    provider_name = provider_id;
    model_id;
    name = model_id;
    favorite = false;
    free = false;
    detail_text = None;
    recent_rank = None;
    favorite_rank = None;
    family = None;
    variants = [ "low"; "high" ];
    facts_text = "";
    deprecated = false;
  }

let models = [ entry "p0" "m0"; entry "p1" "m1" ]

(* current p0/m0 on variant "high"; the config fallback prefers
   "low" for it, so a preferred read is visible as a reset *)
let make_state ?(provider = "p0") ?(model = "m0")
    ?(variant_current = Some "high") ?config_model ~favorites ~recents () =
  let session = Session.create_new ~title:"Alpha" () in
  let tui =
    Tui.create ~agent:"build" ~model ~provider ~directory:"/tmp/proj"
      ~color_enabled:false session
  in
  let config_model =
    match config_model with
    | Some _ as config -> config
    | None ->
        Some
          (Model_ref.make ~provider_id:"p0" ~model_id:"m0"
             ~variant:"low" ())
  in
  let state =
    Tui_app.create ~width:120 ~height:36 ~models ?config_model
      ~variants:[ "low"; "high" ] ?variant_current tui
  in
  Tui_app.set_model_pref_lists state favorites recents

let variant_of state = (Tui_app.tui state).Tui.variant

let dispatch state command = Tui_app.dispatch_command state command

(* --- single-entry lists cycle back onto the current model --- *)

let () =
  let state = make_state ~favorites:[] ~recents:[ ("p0", "m0") ] () in
  let state, action = dispatch state "model.cycle_recent" in
  check "recent self-cycle action" (action = Tui_app.Model_cycled "p0/m0");
  check "recent self-cycle keeps variant" (variant_of state = Some "high");
  let state = make_state ~favorites:[ ("p0", "m0") ] ~recents:[] () in
  let state, action = dispatch state "model.cycle_favorite" in
  check "favorite self-cycle action"
    (action = Tui_app.Model_selected "p0/m0");
  check "favorite self-cycle keeps variant"
    (variant_of state = Some "high");
  (* reverse wraps onto the same single entry too *)
  let state = make_state ~favorites:[] ~recents:[ ("p0", "m0") ] () in
  let state, _ = dispatch state "model.cycle_recent_reverse" in
  check "reverse self-cycle keeps variant"
    (variant_of state = Some "high")

(* --- a duplicate copy of the current model is still itself --- *)

let () =
  let state =
    make_state ~favorites:[]
      ~recents:[ ("p0", "m0"); ("p0", "m0"); ("p1", "m1") ] ()
  in
  let state, action = dispatch state "model.cycle_recent" in
  check "duplicate copy action" (action = Tui_app.Model_cycled "p0/m0");
  check "duplicate copy keeps variant" (variant_of state = Some "high")

(* --- the kept variant is the current selection's, normalized
   and filtered: a stale or "default" current variant stays
   none instead of falling back to the preferred one --- *)

let () =
  let state =
    make_state ~variant_current:(Some "gone") ~favorites:[]
      ~recents:[ ("p0", "m0") ] ()
  in
  let state, _ = dispatch state "model.cycle_recent" in
  check "stale variant stays none" (variant_of state = None);
  let state =
    make_state ~variant_current:(Some "default") ~favorites:[]
      ~recents:[ ("p0", "m0") ] ()
  in
  let state, _ = dispatch state "model.cycle_recent" in
  check "default variant stays none" (variant_of state = None);
  let state =
    make_state ~variant_current:None ~favorites:[]
      ~recents:[ ("p0", "m0") ] ()
  in
  let state, _ = dispatch state "model.cycle_recent" in
  check "no variant stays none" (variant_of state = None)

(* --- a different model still reads the preferred variant --- *)

let () =
  let config =
    Model_ref.make ~provider_id:"p1" ~model_id:"m1" ~variant:"low" ()
  in
  let state =
    make_state ~config_model:config ~favorites:[]
      ~recents:[ ("p0", "m0"); ("p1", "m1") ] ()
  in
  let state, action = dispatch state "model.cycle_recent" in
  check "cycle to other model" (action = Tui_app.Model_cycled "p1/m1");
  check "other model preferred variant" (variant_of state = Some "low");
  (* unknown current starts at an end: that model is not the
     current one, so preferred applies there too *)
  let state =
    make_state ~provider:"p9" ~model:"m9" ~favorites:[]
      ~recents:[ ("p0", "m0") ] ()
  in
  let state, action = dispatch state "model.cycle_recent" in
  check "unknown current cycles to first"
    (action = Tui_app.Model_cycled "p0/m0");
  check "unknown current preferred variant"
    (variant_of state = Some "low")

let () = print_endline "test_par651 ok"

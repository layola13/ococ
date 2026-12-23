(* par595: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,agent}.rs, dialogs/integration/{mod,form}.rs,
   crates/local/src/model_pref.rs, crates/ui/src/form.rs,
   packages/tui/src/component/dialog-{model,model-free,variant,
   agent,integration}.tsx, component/model-options.tsx,
   model-preference.ts, util/{model,connected-provider}.ts).

   Gap fixed: the Favorites/Recent sections map the decoded
   model.json lists themselves (Catalog::of section(&favorites)
   / section(&recent_items); decodeModelPreference/models()
   keeps duplicate entries), so a model listed twice gets two
   section rows. The replica derived both sections from the
   per-entry ranks, which collapse duplicates to one row. The
   decoded lists now ride the state (wiring feeds them with the
   catalog; favorite toggle / recent select update them with
   favoriteModels/recentModels semantics) and the dialog maps
   them, favorites from the at-open snapshot, recents fresh. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par595: " ^ name)

let model ?(favorite = false) ?(free = false) ?recent_rank ?favorite_rank
    ?(deprecated = false) provider_id model_id name : Tui_dialog.model_entry =
  {
    provider_id;
    provider_name = provider_id;
    model_id;
    name;
    favorite;
    free;
    detail_text = None;
    recent_rank;
    favorite_rank;
    family = None;
    variants = [];
    facts_text = "";
    deprecated;
  }

let section_values dialog category =
  Tui_dialog.visible_options dialog
  |> List.filter (fun (item : Tui_dialog.item) ->
         item.category = Some category)
  |> List.map (fun (item : Tui_dialog.item) -> item.value)

let values dialog =
  List.map
    (fun (item : Tui_dialog.item) -> item.value)
    (Tui_dialog.visible_options dialog)

(* --- decode keeps duplicates --- *)

let () =
  let json =
    match
      Json.parse
        {|{"recent":[{"providerID":"p1","modelID":"alpha"},
                     {"providerID":"p1","modelID":"alpha"}],
           "favorite":[{"providerID":"p1","modelID":"beta"},
                       {"providerID":"p1","modelID":"beta"}]}|}
    with
    | Ok json -> json
    | Error _ -> failwith "par595: parse"
  in
  let pref = Model_preference.decode json in
  check "decode duplicate recents" (List.length pref.recent = 2);
  check "decode duplicate favorites" (List.length pref.favorite = 2)

(* --- dialog sections map the lists, duplicates included --- *)

let models =
  [
    model ~favorite:true ~favorite_rank:0 ~recent_rank:2 "p1" "alpha"
      "Alpha";
    model ~recent_rank:0 "p1" "beta" "Beta";
    model ~deprecated:true ~recent_rank:1 "p2" "old" "Old";
    model "p2" "gamma" "Gamma";
  ]

let () =
  let dialog =
    Tui_dialog.model_dialog
      ~favorites_at_open:[ ("p1", "alpha"); ("p1", "alpha") ]
      ~recent_at_open:
        [ ("p1", "beta"); ("p1", "beta"); ("p2", "old"); ("p9", "gone") ]
      ~recents_current:
        [
          ("p1", "beta");
          ("p1", "beta");
          ("p1", "alpha");
          ("p2", "old");
          ("p9", "gone");
        ]
      models
  in
  check "duplicate favorite rows"
    (section_values dialog "Favorites" = [ "p1/alpha"; "p1/alpha" ]);
  (* alpha is a favorite at open, so its recent entry is filtered;
     the deprecated recent keeps its row; the unknown one drops *)
  check "duplicate recent rows"
    (section_values dialog "Recent"
    = [ "p1/beta"; "p1/beta"; "p2/old" ]);
  (* without the lists the ranks stand in: one row each *)
  let dialog = Tui_dialog.model_dialog models in
  check "rank fallback favorites"
    (section_values dialog "Favorites" = [ "p1/alpha" ]);
  check "rank fallback recents"
    (section_values dialog "Recent" = [ "p1/beta"; "p2/old" ])

(* --- free dialog: duplicates do not multiply rows --- *)

let () =
  let free_models =
    [
      model ~free:true ~favorite:true ~favorite_rank:0 ~recent_rank:1
        "opencode" "free-a" "Free A";
      model ~free:true ~recent_rank:0 "opencode" "free-b" "Free B";
    ]
  in
  let dialog =
    Tui_dialog.model_dialog ~connected:false
      ~favorites_at_open:
        [ ("opencode", "free-a"); ("opencode", "free-a") ]
      ~recent_at_open:
        [
          ("opencode", "free-b");
          ("opencode", "free-b");
          ("opencode", "free-a");
        ]
      free_models
  in
  check "free dialog title" (dialog.title = "Free models");
  check "free favorites first, no duplicate rows"
    (values dialog = [ "opencode/free-a"; "opencode/free-b" ])

(* --- state: lists feed the dialog and track toggle/select --- *)

let make_state models =
  let session = Session.create_new ~title:"par595" () in
  let tui =
    Tui.create ~agent:"build" ~model:"alpha" ~provider:"p1"
      ~directory:"/tmp" ~color_enabled:false session
  in
  Tui_app.create ~width:120 ~height:36 ~models tui

let dialog_of state =
  match state.Tui_app.dialog with
  | Some (_, dialog) -> dialog
  | None -> failwith "par595: no model dialog"

let () =
  let state =
    Tui_app.set_model_pref_lists (make_state models)
      [ ("p1", "alpha"); ("p1", "alpha") ]
      [ ("p1", "beta"); ("p1", "beta"); ("p2", "old") ]
  in
  let state, _ = Tui_app.dispatch_command state "model.list" in
  let dialog = dialog_of state in
  check "state duplicate favorites"
    (section_values dialog "Favorites" = [ "p1/alpha"; "p1/alpha" ]);
  check "state duplicate recents"
    (section_values dialog "Recent"
    = [ "p1/beta"; "p1/beta"; "p2/old" ]);
  (* unfavoriting removes both copies (favoriteModels by key);
     the open dialog keeps its at-open section until reopen *)
  let state = Tui_app.model_favorite_toggled state "p1/alpha" false in
  let state, _ = Tui_app.dispatch_command state "model.list" in
  check "unfavorite drops duplicate rows on reopen"
    (section_values (dialog_of state) "Favorites" = []);
  (* selecting beta makes it the sole recent entry (recentModels
     dedups by key), ahead of the rest *)
  let state = Tui_app.with_recent_model state "p1/beta" in
  let state, _ = Tui_app.dispatch_command state "model.list" in
  check "recent select dedups"
    (section_values (dialog_of state) "Recent"
    = [ "p1/beta"; "p2/old" ]);
  (* favoriting gamma prepends it, duplicates of others untouched *)
  let state =
    Tui_app.set_model_pref_lists (make_state models)
      [ ("p1", "alpha"); ("p1", "alpha") ]
      []
  in
  let state = Tui_app.model_favorite_toggled state "p2/gamma" true in
  let state, _ = Tui_app.dispatch_command state "model.list" in
  check "favorite prepend keeps duplicates"
    (section_values (dialog_of state) "Favorites"
    = [ "p2/gamma"; "p1/alpha"; "p1/alpha" ])

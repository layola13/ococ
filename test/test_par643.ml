open Ocaml_opencode_lib

(* par643 dialogs/connect/model: model cycle walks the decoded
   preference list, duplicates included, vs v2.6.6
   (packages/cli-rs/crates/tui/src/local.rs cycle/cycle_favorite,
   read as text only).

   local.rs cycle: recent = self.recent() filtered to
   catalog-valid models; the current position is
   recent.iter().position(...), the first occurrence; the next
   index wraps at the ends. cycle_favorite is the same over
   favorite(), with the empty-list toast. decode
   (crates/local/src/model_pref.rs models()) keeps duplicate
   entries, so a model listed twice in model.json occupies two
   cycle positions. The replica walked the per-entry ranks,
   which collapse duplicates to one position. *)

let assert_ cond msg = if not cond then failwith msg

let entry ?(name = "") provider_id model_id recent_rank favorite_rank :
    Tui_dialog.model_entry =
  {
    Tui_dialog.provider_id;
    provider_name = provider_id;
    model_id;
    name = (if name = "" then model_id else name);
    favorite = favorite_rank <> None;
    free = false;
    detail_text = None;
    recent_rank;
    favorite_rank;
    family = None;
    variants = [];
    facts_text = "";
    deprecated = false;
  }

let models =
  [
    entry "p0" "m0" (Some 0) (Some 0);
    entry "p1" "m1" (Some 2) (Some 2);
    entry "p2" "m2" (Some 3) (Some 3);
  ]

let make_state ?(provider = "p0") ?(model = "m0") ?(models = models)
    ?pref_lists () =
  let session = Session.create_new ~title:"Alpha" () in
  let tui =
    Tui.create ~agent:"build" ~model ~provider ~directory:"/tmp/proj"
      ~color_enabled:false session
  in
  let state = Tui_app.create ~width:120 ~height:36 ~models tui in
  match pref_lists with
  | Some (favorites, recents) ->
      Tui_app.set_model_pref_lists state favorites recents
  | None -> state

let dispatch state command = Tui_app.dispatch_command state command

let () =
  (* recent [m0, m0, m1], current m0: forward lands on m0's own
     second copy, not on m1; forward again still reads the first
     occurrence as the position, so it stays on m0 *)
  let state =
    make_state
      ~pref_lists:([], [ ("p0", "m0"); ("p0", "m0"); ("p1", "m1") ])
      ()
  in
  let state, action = dispatch state "model.cycle_recent" in
  assert_ (action = Tui_app.Model_cycled "p0/m0")
    "duplicate recent: forward lands on the second copy";
  let state, action = dispatch state "model.cycle_recent" in
  assert_ (action = Tui_app.Model_cycled "p0/m0")
    "duplicate recent: position is the first occurrence";
  (* reverse from m0 wraps past both copies to m1 *)
  let _state, action = dispatch state "model.cycle_recent_reverse" in
  assert_ (action = Tui_app.Model_cycled "p1/m1")
    "duplicate recent: reverse wraps to the last entry";

  (* recent [m1, m0, m0], current m0: reverse steps to m1 (the
     first occurrence's predecessor), forward to the second m0 *)
  let state =
    make_state
      ~pref_lists:([], [ ("p1", "m1"); ("p0", "m0"); ("p0", "m0") ])
      ()
  in
  let _state, action = dispatch state "model.cycle_recent_reverse" in
  assert_ (action = Tui_app.Model_cycled "p1/m1")
    "duplicate recent tail: reverse uses first occurrence";
  let _state, action = dispatch state "model.cycle_recent" in
  assert_ (action = Tui_app.Model_cycled "p0/m0")
    "duplicate recent tail: forward lands on the second copy";

  (* favorite duplicates behave the same, and cycle_favorite
     reports Model_selected (it adds a recent entry) *)
  let state =
    make_state
      ~pref_lists:([ ("p0", "m0"); ("p0", "m0"); ("p1", "m1") ], [])
      ()
  in
  let state, action = dispatch state "model.cycle_favorite" in
  assert_ (action = Tui_app.Model_selected "p0/m0")
    "duplicate favorite: forward lands on the second copy";
  let _state, action = dispatch state "model.cycle_favorite_reverse" in
  assert_ (action = Tui_app.Model_selected "p1/m1")
    "duplicate favorite: reverse wraps to the last entry";

  (* entries the catalog does not carry are filtered before
     positions are read (is_valid), for both cycles *)
  let state =
    make_state
      ~pref_lists:
        ( [ ("px", "mx") ],
          [ ("px", "mx"); ("p0", "m0"); ("py", "my"); ("p1", "m1") ] )
      ()
  in
  let _state, action = dispatch state "model.cycle_recent" in
  assert_ (action = Tui_app.Model_cycled "p1/m1")
    "invalid recent entries leave the cycle";
  let _state, action = dispatch state "model.cycle_favorite" in
  assert_ (action = Tui_app.Continue)
    "all-invalid favorites toast instead of cycling";

  (* a duplicated catalog row: the cycle resolves the identity
     through the first catalog entry, like ModelIndex::get *)
  let dup_models =
    [
      entry ~name:"First" "p0" "m0" (Some 1) None;
      entry ~name:"Second" "p0" "m0" (Some 1) None;
      entry "p1" "m1" (Some 0) None;
    ]
  in
  let state =
    make_state ~provider:"p1" ~model:"m1" ~models:dup_models
      ~pref_lists:([], [ ("p1", "m1"); ("p0", "m0") ])
      ()
  in
  let state, action = dispatch state "model.cycle_recent" in
  assert_ (action = Tui_app.Model_cycled "p0/m0")
    "duplicate catalog row: cycle lands on the identity";
  assert_ ((Tui_app.tui state).Tui.model_label = "First")
    "duplicate catalog row: first entry names the model";

  (* unknown current starts at an end, duplicates or not *)
  let state =
    make_state ~provider:"p9" ~model:"m9"
      ~pref_lists:([], [ ("p0", "m0"); ("p0", "m0"); ("p1", "m1") ])
      ()
  in
  let _state, action = dispatch state "model.cycle_recent" in
  assert_ (action = Tui_app.Model_cycled "p0/m0")
    "unknown current: forward starts at the first entry";
  let _state, action = dispatch state "model.cycle_recent_reverse" in
  assert_ (action = Tui_app.Model_cycled "p1/m1")
    "unknown current: reverse starts at the last entry";

  (* no decoded lists (hand-built state): the entry ranks stand
     in, as before *)
  let state = make_state () in
  let state, action = dispatch state "model.cycle_recent" in
  assert_ (action = Tui_app.Model_cycled "p1/m1")
    "rank fallback: recent order by rank";
  let _state, action = dispatch state "model.cycle_favorite_reverse" in
  assert_ (action = Tui_app.Model_selected "p0/m0")
    "rank fallback: favorite reverse steps by rank";

  print_endline "test_par643 ok"

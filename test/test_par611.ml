(* par611: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/{form,toast}.rs, crates/local/src/model_pref.rs,
   crates/tui/src/local.rs).

   Gap fixed: a catalog listing the same provider/model twice
   keeps both rows (Catalog::of maps ModelIndex::models as-is),
   and a search ranks equal-tier rows by their row index
   (Catalog::options sort key (tier, !priority, recent, index)).
   The replica keyed order_rank by identity in a hash table with
   replace, so both copies took the last copy's rank and a model
   listed between them jumped ahead of the first copy. The rank
   now rides each catalog row; the pinned Favorites/Recent lookup
   keeps the first copy, like ModelIndex::get (or_insert). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par611: " ^ name)

let model ?(provider_name = None) ?(free = false) ?family provider_id model_id
    name : Tui_dialog.model_entry =
  {
    provider_id;
    provider_name = Option.value provider_name ~default:provider_id;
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

let searched dialog filter =
  Tui_dialog.visible_options { dialog with Tui_dialog.filter }
  |> List.map (fun (item : Tui_dialog.item) -> item.value)

let titles dialog =
  Tui_dialog.visible_options dialog
  |> List.map (fun (item : Tui_dialog.item) -> item.title)

(* --- duplicate identity: search keeps catalog row order --- *)

let duplicates =
  [
    model "p1" "dup" "Alpha";
    model "p1" "mid" "Alpha Mid";
    model "p1" "dup" "Alpha";
  ]

let () =
  let dialog = Tui_dialog.model_dialog duplicates in
  check "duplicate rows both list"
    (searched dialog "" = [ "p1/dup"; "p1/mid"; "p1/dup" ]);
  check "search ranks duplicates by row, not last copy"
    (searched dialog "alpha" = [ "p1/dup"; "p1/mid"; "p1/dup" ]);
  (* not connected, an integration named: same catalog search *)
  let dialog =
    Tui_dialog.model_dialog ~connected:false ~integration_id:"p1" duplicates
  in
  check "integration search ranks duplicates by row"
    (searched dialog "alpha" = [ "p1/dup"; "p1/mid"; "p1/dup" ]);
  (* the free picker already ranks by filtered position *)
  let dialog =
    Tui_dialog.model_dialog ~connected:false
      [
        model ~free:true "p1" "dup" "Alpha";
        model ~free:true "p1" "mid" "Alpha";
        model ~free:true "p1" "dup" "Alpha";
      ]
  in
  check "free search ranks duplicates by row"
    (searched dialog "alpha" = [ "p1/dup"; "p1/mid"; "p1/dup" ])

(* --- collapsed: a category in two segments flushes each --- *)

let () =
  let dialog =
    Tui_dialog.model_dialog
      [
        model ~provider_name:(Some "Same") ~family:"f" "opencode-go" "a2"
          "Alpha 2";
        model ~provider_name:(Some "Same") ~family:"f" "opencode-go" "a1"
          "Alpha 1";
        model ~provider_name:(Some "Other") "other" "x" "Xray";
        model ~provider_name:(Some "Same") ~family:"g" "zzz" "b2" "Beta 2";
        model ~provider_name:(Some "Same") ~family:"g" "zzz" "b1" "Beta 1";
      ]
  in
  (* collapsed flushes +1 more at each segment end; the select
     then merges the two Same segments into one group
     (ui/select.rs recompute groups by category name) *)
  check "each Same segment gets its own +1 more, groups merge"
    (titles dialog
     = [ "Alpha 2"; "+1 more"; "Beta 2"; "+1 more"; "Xray" ])

(* --- variant dialog: Default first, named duplicates kept --- *)

let () =
  let dialog =
    Tui_dialogs.variant_dialog ~current:"high"
      [ "low"; "default"; "high"; "high" ]
  in
  check "variant rows"
    (titles dialog = [ "Default"; "low"; "high"; "high" ]);
  check "variant current focuses first high"
    ((Tui_dialog.selected_option dialog
      |> Option.map (fun (item : Tui_dialog.item) -> item.value))
     = Some "high")

let () = print_endline "test_par611 ok"

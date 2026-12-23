(* par613: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   context/session-tabs-model.ts, feature-plugins/sidebar/
   {context,footer,limit}.tsx, util/{connected-provider,
   permission,session,diff,form}.ts, routes/session/form.tsx,
   feature-plugins/system/diff-viewer.tsx, mini/{catalog,
   session,prompt,permission}.shared.ts, mini/footer.width.ts,
   routes/session/composer/tabs.ts, and the cli-rs mini
   prompt/{history,parts}.rs + footers/menu.rs twins).

   Gap fixed (mini catalog cost): catalog.shared.ts
   defaultCost prices a model by its untiered cost entry
   (find tier === undefined, else the first entry; an
   all-zero list reads 0, no entries is no cost), and the
   mini model menu's Free footer reads exactly that
   (footer.command.tsx model.cost?.input === 0). ococ's mini
   catalog took the first cost entry's input, so a config
   cost array listing a context tier before the base entry
   (models_catalog overlay_cost keeps config order) priced
   the model by the tier: a tiered-free/base-paid opencode
   model read Free, and a tiered-paid/base-free one lost
   its Free footer. *)

open Ocaml_opencode_lib
module S = Mini_service

let check name cond = if not cond then failwith ("par613: " ^ name)

let cost ?tier_size input =
  {
    Models_catalog.tier_size;
    input;
    output = 0.;
    cache_read = 0.;
    cache_write = 0.;
  }

let default = Models_catalog.default_cost_input

(* --- defaultCost selection --- *)

let () =
  check "no entries is no cost" (default [] = None);
  check "untiered entry prices the model"
    (default [ cost 3. ] = Some 3.);
  check "tier listed first does not price the model"
    (default [ cost ~tier_size:200_000 0.; cost 5. ] = Some 5.);
  check "base-free keeps zero past a paid tier"
    (default [ cost ~tier_size:200_000 5.; cost 0. ] = Some 0.);
  check "first untiered entry wins"
    (default [ cost ~tier_size:100_000 9.; cost 2.; cost 7. ]
    = Some 2.);
  check "no untiered entry falls back to the first"
    (default [ cost ~tier_size:100_000 4.; cost ~tier_size:200_000 6. ]
    = Some 4.);
  check "all-zero tiers read zero"
    (default [ cost ~tier_size:100_000 0.; cost ~tier_size:200_000 0. ]
    = Some 0.)

(* --- the Free footer reads the default cost --- *)

let menu_footer costs =
  let model =
    {
      S.id = "m1";
      name = "Model One";
      cost_input = default costs;
      status = "active";
      variants = [];
    }
  in
  match
    S.model_menu ~current:None
      [ { S.id = "opencode"; name = "OpenCode"; models = [ model ] } ]
  with
  | [ item ] -> item.S.footer
  | _ -> failwith "par613: menu shape"

let () =
  check "tiered-free base-paid is not Free"
    (menu_footer [ cost ~tier_size:200_000 0.; cost 5. ]
    = Some "m1");
  check "tiered-paid base-free is Free"
    (menu_footer [ cost ~tier_size:200_000 5.; cost 0. ]
    = Some "Free");
  check "no cost entries is not Free"
    (menu_footer [] = Some "m1")

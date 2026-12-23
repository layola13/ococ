(* par615: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/{form,select,fuzzy}.rs, crates/tui/src/local.rs,
   crates/local/src/model_pref.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx).

   No provable new 1:1 gap found in this lane: the model catalog
   (sections, collapsed versions, tier/variant/slash search, free
   picker), the integration list / manage-accounts / method /
   key / OAuth / command / external flows, the connect form, and
   the Go upsell already match.  (The google-ai-plan sign-in
   preset still reads gemini-helium, the v2.6.6 spelling par431
   pinned; the reference tree's later rename is post-tag.)  The
   probes below pin edge semantics the earlier rescans had not
   locked:
   - a variant word first in the query, with a provider/model
     rest, still names the variant, and the picked spelling is
     the first variant id matching case-insensitively;
   - a slash-only search lists every catalog row, and
     "provider/" also lists another provider's model whose id
     itself starts with that provider (the whole-search reading);
   - expanding a collapsed category name shared by two provider
     segments expands both and drops both "+N more" rows
     (expanded is a set of category names);
   - duplicate integration rows: the opencode-go gate reads each
     row's own credentials, a listed-under row hides while any
     parent row stands, and equal sort keys keep list order;
   - the manage-accounts delete-confirm title is the row title
     the filter searches, so the account label no longer matches
     while the confirm is armed. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par615: " ^ name)

let model ?(provider_name = None) ?(free = false) ?family
    ?(variants = []) provider_id model_id name : Tui_dialog.model_entry =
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
    variants;
    facts_text = "";
    deprecated = false;
  }

let searched dialog filter =
  Tui_dialog.visible_options { dialog with Tui_dialog.filter }

let values dialog filter =
  searched dialog filter
  |> List.map (fun (item : Tui_dialog.item) -> item.value)

let titles dialog =
  Tui_dialog.visible_options dialog
  |> List.map (fun (item : Tui_dialog.item) -> item.title)

(* --- variant word first, slash rest, first case-variant picked --- *)

let () =
  let dialog =
    Tui_dialog.model_dialog
      [
        model ~variants:[ "High"; "HIGH"; "low" ] "acme" "alpha" "Alpha";
        model ~variants:[ "high" ] "acme" "alphabet" "Alphabet";
        model ~variants:[ "low" ] "acme" "beta" "Beta";
      ]
  in
  let found = searched dialog "high acme/alpha" in
  check "variant-first slash search lists the variant models"
    (List.map (fun (item : Tui_dialog.item) -> item.value) found
     = [ "acme/alpha"; "acme/alphabet" ]);
  check "picked variant is the first case-insensitive id"
    (List.map (fun (item : Tui_dialog.item) -> item.picked_variant) found
     = [ Some "High"; Some "high" ])

(* --- slash-only and provider/ searches --- *)

let () =
  let dialog =
    Tui_dialog.model_dialog
      [
        model "p1" "a1" "Alpha";
        model "p2" "b1" "Beta";
        model "p1" "p2/alpha" "Gamma";
      ]
  in
  check "slash-only search lists every row in catalog order"
    (values dialog "/" = [ "p1/a1"; "p1/p2/alpha"; "p2/b1" ]);
  check "provider/ lists its rows and the whole-id reading"
    (values dialog "p2/" = [ "p1/p2/alpha"; "p2/b1" ])

(* --- expanding a shared category name expands both segments --- *)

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
  check "collapsed segments each carry +1 more"
    (titles dialog
     = [ "Alpha 2"; "+1 more"; "Beta 2"; "+1 more"; "Xray" ]);
  let expanded = { dialog with Tui_dialog.model_expanded = [ "Same" ] } in
  check "expanding the shared name expands both segments"
    (titles expanded
     = [ "Alpha 2"; "Alpha 1"; "Beta 2"; "Beta 1"; "Xray" ])

(* --- duplicate integration rows --- *)

let cred id label =
  Auth_models.Credential_connection
    { id; label; method_name = "key"; status = None; identity = None }

let integration ?(connections = []) id name =
  Connect.integration ~id ~name
    ~methods:[ Auth_login.Key_method { label = None; form = None } ]
    ~connections ()

let () =
  let go_env =
    integration
      ~connections:
        [ Auth_models.Env_connection { name = "GO_KEY"; status = None } ]
      "opencode-go" "OpenCode Go"
  in
  let go_key =
    integration ~connections:[ cred "g1" "Go" ] "opencode-go" "OpenCode Go"
  in
  let anthropic1 = integration "anthropic" "Anthropic" in
  let anthropic2 = integration "anthropic" "Anthropic" in
  let claude = integration "claude-agent" "Claude Agent" in
  let options =
    Connect.options [ anthropic1; go_env; claude; anthropic2; go_key ]
  in
  check "go gate per row, listed-under hidden, duplicates stable"
    (List.map
       (fun (item : Connect.integration) -> (item.id, item.connections <> []))
       options
     = [
         ("opencode-go", true);
         ("anthropic", false);
         ("anthropic", false);
       ])

(* --- delete-confirm title is what the filter searches --- *)

let () =
  let item =
    integration
      ~connections:[ cred "w1" "Work"; cred "h1" "Home" ]
      "acme" "Acme"
  in
  let choices = Connect.choices [ item ] in
  let dialog =
    Connect.accounts_dialog ~new_designs:true ~deleting:"w1" [ item ]
      choices
  in
  let filtered filter =
    Tui_dialog.visible_options { dialog with Tui_dialog.filter }
    |> List.map (fun (item : Tui_dialog.item) -> item.title)
  in
  check "armed confirm matches its own wording"
    (filtered "press" = [ "Press ctrl+d again to confirm" ]);
  check "armed confirm no longer matches the account label"
    (filtered "work" = [])

let () = print_endline "test_par615 ok"

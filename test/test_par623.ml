(* par623: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/{select,fuzzy,toast,form}.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx,
   packages/tui/src/routes/session/index.tsx).

   Gap fixed: the Go upsell claim stored lastSeenAt rounded to
   the nearest millisecond. dialogs/go_upsell.rs claim writes
   json!(now as i64) -- truncation toward zero, saturating at
   the i64 ends (the TS writer's Date.now() is already whole).
   The replica's clock is fractional, so a claim at x.9 stored
   x+1, a millisecond in the future. The stored value now
   truncates (NaN as 0, as the cast reads).

   Probes pin edges the earlier rescans had not locked:
   - variant ids are filtered case-sensitively: a "Default" or
     "DEFAULT" variant survives beside the synthetic Default row
     and picking it sets that exact variant, while a current
     variant no row carries leaves the selection on Default;
   - the free-models picker ranks a search favorites-at-open
     first over the fuzzy score, and its unfiltered order is
     favorites, then recents-at-open, then server order;
   - toast show() replaces an unpaused current toast even while
     plugin toasts wait (only a paused toast or a host queue
     makes it queue), the plugin waiting list caps at four
     dropping the oldest, dismiss serves the host queue before
     the plugin waiting list, and a toast dismissed into while
     paused keeps its full remaining time;
   - the key prompt submits a whitespace key verbatim (only the
     empty key is ignored), and rename trimming is Rust
     whitespace: a no-break space goes, a byte-order mark stays
     and is a name. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par623: " ^ name)

(* --- Go claim truncates, never rounds --- *)

let () =
  let claim now_ms =
    Tui_screens.go_upsell_claim_json ~now_ms (Json.Object [])
    |> Json.to_string
  in
  check "fractional claim truncates" (claim 2000.9 = {|{"lastSeenAt":2000}|});
  check "half millisecond truncates" (claim 2000.5 = {|{"lastSeenAt":2000}|});
  check "negative claim truncates toward zero"
    (claim (-1.9) = {|{"lastSeenAt":-1}|});
  check "nan claim reads zero" (claim Float.nan = {|{"lastSeenAt":0}|});
  check "huge claim saturates"
    (claim 1e30 = {|{"lastSeenAt":9223372036854775807}|});
  check "huge negative claim saturates"
    (claim (-1e30) = {|{"lastSeenAt":-9223372036854775808}|});
  check "store json truncates too"
    (Tui_screens.go_upsell_store_to_json
       { Tui_screens.last_seen_at = Some 42.9; dont_show = true }
     |> Json.to_string
     = {|{"lastSeenAt":42,"dontShow":true}|})

(* --- variant ids filter case-sensitively --- *)

let () =
  let dialog =
    Tui_dialogs.variant_dialog ~current:"Default"
      [ "Default"; "default"; "DEFAULT"; "high" ]
  in
  check "capital variants survive beside the Default row"
    (List.map
       (fun (item : Tui_dialog.item) -> (item.value, item.title))
       dialog.Tui_dialog.options
     = [
         ("default", "Default");
         ("Default", "Default");
         ("DEFAULT", "DEFAULT");
         ("high", "high");
       ]);
  check "current capital Default selects its own row"
    (dialog.Tui_dialog.selected = 1);
  check "picking capital Default sets that variant"
    (Tui_dialogs.variant_value "Default" = Some "Default");
  check "picking the Default row clears the variant"
    (Tui_dialogs.variant_value "default" = None);
  let missing =
    Tui_dialogs.variant_dialog ~current:"gone" [ "low"; "high" ]
  in
  check "unknown current stays named, selection on Default"
    (missing.Tui_dialog.current = Some "gone"
     && missing.Tui_dialog.selected = 0);
  let none = Tui_dialogs.variant_dialog [] in
  check "no variants is just the Default row, current default"
    (List.map (fun (item : Tui_dialog.item) -> item.value)
       none.Tui_dialog.options
     = [ "default" ]
     && none.Tui_dialog.current = Some "default"
     && not none.Tui_dialog.render_filter)

(* --- free models: favorites over score, then recents --- *)

let model provider_id model_id name : Tui_dialog.model_entry =
  {
    provider_id;
    provider_name = provider_id;
    model_id;
    name;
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

let () =
  let dialog =
    Tui_dialog.model_dialog ~connected:false
      ~favorites_at_open:[ ("zeta", "b") ]
      ~recent_at_open:[ ("zeta", "c"); ("zeta", "a") ]
      [
        model "zeta" "a" "Alpha";
        model "zeta" "b" "Alphabet";
        model "zeta" "c" "Gamma";
        model "zeta" "d" "Delta";
      ]
  in
  let values filter =
    Tui_dialog.visible_options { dialog with Tui_dialog.filter }
    |> List.map (fun (item : Tui_dialog.item) -> item.value)
  in
  check "unfiltered: favorite, then recents, then server order"
    (values "" = [ "zeta/b"; "zeta/c"; "zeta/a"; "zeta/d" ]);
  check "search: favorite first over the exact-match score"
    (values "alpha" = [ "zeta/b"; "zeta/a" ]);
  check "search reads the title only, not the provider"
    (values "zeta" = [])

(* --- toast queue edges --- *)

let toast ?keep ?duration_ms message =
  Tui_screens.toast_make ?keep ?duration_ms
    ~variant:Tui_screens.Toast_info message

let current_message state =
  Option.map (fun (toast : Tui_screens.toast) -> toast.message)
    state.Tui_screens.current

let waiting_messages state =
  List.map
    (fun (toast : Tui_screens.toast) -> toast.message)
    state.Tui_screens.waiting

let () =
  (* a kept host toast holds plugin toasts; a new host toast
     replaces it anyway, the waiting list stays behind *)
  let state =
    Tui_screens.toast_show ~now_ms:0. Tui_screens.toast_empty
      (toast ~keep:true "host")
  in
  let state =
    Tui_screens.toast_show_plugin ~now_ms:0. state (toast "plugin1")
  in
  check "plugin waits behind the kept host toast"
    (current_message state = Some "host"
     && waiting_messages state = [ "plugin1" ]
     && Tui_screens.toast_pending state = 1);
  let state =
    Tui_screens.toast_show ~now_ms:10. state (toast "host2")
  in
  check "host show replaces despite the waiting plugin toast"
    (current_message state = Some "host2"
     && waiting_messages state = [ "plugin1" ]);
  let state = Tui_screens.toast_dismiss ~now_ms:20. state in
  check "dismiss then serves the waiting plugin toast"
    (current_message state = Some "plugin1"
     && Tui_screens.toast_pending state = 0)

let () =
  (* the waiting list caps at four, oldest dropped *)
  let state =
    Tui_screens.toast_show ~now_ms:0. Tui_screens.toast_empty
      (toast ~keep:true "host")
  in
  let state =
    List.fold_left
      (fun state n ->
        Tui_screens.toast_show_plugin ~now_ms:0. state
          (toast ("plugin" ^ string_of_int n)))
      state [ 1; 2; 3; 4; 5 ]
  in
  check "fifth waiting plugin toast drops the oldest"
    (waiting_messages state
     = [ "plugin2"; "plugin3"; "plugin4"; "plugin5" ])

let () =
  (* paused: host toasts queue, dismiss serves them before the
     plugin waiting list, and the next toast keeps its full
     remaining time while still paused *)
  let state =
    Tui_screens.toast_show ~now_ms:0. Tui_screens.toast_empty
      (toast ~duration_ms:1000 "first")
  in
  let state = Tui_screens.toast_pause ~now_ms:400. state in
  let state =
    Tui_screens.toast_show_plugin ~now_ms:400. state
      (toast ~duration_ms:2000 "plugin")
  in
  let state =
    Tui_screens.toast_show ~now_ms:400. state
      (toast ~duration_ms:3000 "host")
  in
  check "paused host toast queues behind, pending counts both"
    (current_message state = Some "first"
     && Tui_screens.toast_pending state = 2);
  let state = Tui_screens.toast_dismiss ~now_ms:500. state in
  check "dismiss serves the host queue before plugin waiting"
    (current_message state = Some "host" && state.Tui_screens.paused);
  check "paused next toast does not expire"
    (not (Tui_screens.toast_expired ~now_ms:100_000. state));
  let state = Tui_screens.toast_resume ~now_ms:100_000. state in
  check "resumed toast keeps its full duration"
    (not (Tui_screens.toast_expired ~now_ms:102_999. state)
     && Tui_screens.toast_expired ~now_ms:103_000. state)

(* --- key prompt and rename trimming --- *)

let () =
  check "empty key is ignored" (Connect.key_submit "" = None);
  check "whitespace key submits verbatim"
    (Connect.key_submit "  " = Some "  ");
  check "rename trims a no-break space"
    (Connect.rename_label "\xc2\xa0Work\xc2\xa0" = Some "Work");
  check "rename keeps a byte-order mark as a name"
    (Connect.rename_label "\xef\xbb\xbf" = Some "\xef\xbb\xbf");
  check "rename of Rust whitespace only is ignored"
    (Connect.rename_label " \xc2\x85\t" = None)

let () = print_endline "test_par623 ok"

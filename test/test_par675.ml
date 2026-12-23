(* par675: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/{select,form}.rs, crates/tui/src/local.rs,
   crates/local/src/model_pref.rs; packages/tui/src/component/
   dialog-{model,model-free,variant,integration}.tsx,
   component/model-options.tsx).

   No provable gap found in this pass: the model catalog/search/
   collapse/free list, the integration list/manage/method/form/
   oauth/command flows and the connected toast all matched the
   cli-rs twin (or the TS side an earlier line pinned). These
   probes pin edges no earlier par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par675: " ^ name)

let credential ?identity ?status id label =
  Auth_models.Credential_connection
    { id; label; method_name = "oauth"; status; identity }

let env_connection ?status name = Auth_models.Env_connection { name; status }

let integration ?(methods = []) ?(connections = []) id name =
  Connect.integration ~id ~name ~methods ~connections ()

(* --- poll settle wording and the unloaded retry boundary
   (dialogs/integration Oauth::poll / Command::poll, unloaded():
   a not-found status error retries only while now < expires) --- *)

let () =
  check "poll pending again"
    (Connect.poll_step ~oauth:true (Connect.Pending None)
     = Connect.Poll_again);
  check "poll complete connects"
    (Connect.poll_step ~oauth:false Connect.Complete
     = Connect.Poll_connected);
  check "poll failed toasts message"
    (Connect.poll_step ~oauth:true (Connect.Failed "nope")
     = Connect.Poll_toast_close "nope");
  check "oauth expired wording"
    (Connect.poll_step ~oauth:true Connect.Expired
     = Connect.Poll_toast_close "Authorization expired");
  check "command expired wording"
    (Connect.poll_step ~oauth:false Connect.Expired
     = Connect.Poll_toast_close "Authentication expired");
  check "not-found before expiry retries"
    (Connect.poll_error ~now_ms:999 ~expires_ms:1000 ~not_found:true
       ~message:"gone"
     = Connect.Poll_again);
  check "not-found at expiry settles"
    (Connect.poll_error ~now_ms:1000 ~expires_ms:1000 ~not_found:true
       ~message:"gone"
     = Connect.Poll_toast_close "gone");
  check "other error settles at once"
    (Connect.poll_error ~now_ms:0 ~expires_ms:1000 ~not_found:false
       ~message:"boom"
     = Connect.Poll_toast_close "boom")

(* --- oauth link rows at degenerate widths (dialogs/integration
   link_text: width saturates at 0, the second row is
   select::truncate, whose len 0 still yields the ellipsis; a
   separator at position 0 is not a cut) --- *)

let () =
  check "link width zero"
    (Connect.link_rows ~terminal_width:8 "https://example.com/x"
     = [ ""; "\u{2026}" ]);
  check "link width one truncates rest"
    (Connect.link_rows ~terminal_width:9 "abcdef" = [ "a"; "\u{2026}" ]);
  check "link width one keeps single rest"
    (Connect.link_rows ~terminal_width:9 "ab" = [ "a"; "b" ]);
  check "link separator at zero is no cut"
    (Connect.link_rows ~terminal_width:14 "/abcdef" = [ "/abcde"; "f" ]);
  check "link exact width stays one row"
    (Connect.link_rows ~terminal_width:14 "123456" = [ "123456" ])

(* --- device code extraction (OAUTH_CODE /[A-Z0-9]{4}-[A-Z0-9]{4,5}/:
   a sixth tail character is left behind, a failed head does not
   stop the scan, lowercase never matches) --- *)

let () =
  check "oauth code tail capped at five"
    (Connect.oauth_code "code ABCD-EFGHIJ now" = Some "ABCD-EFGHI");
  check "oauth code after failed head"
    (Connect.oauth_code "ABC-ABCD-EFGH" = Some "ABCD-EFGH");
  check "oauth code lowercase is none"
    (Connect.oauth_code "abcd-efgh" = None);
  check "oauth code short tail is none"
    (Connect.oauth_code "ABCD-EFG" = None);
  check "oauth code digits count"
    (Connect.oauth_code "1234-56789" = Some "1234-56789")

(* --- unversioned titles (dialogs/model.rs unversioned: a number
   goes unless a letter or digit follows it, dotted versions go
   whole) --- *)

let () =
  check "unversioned dotted version"
    (Tui_dialog.model_unversioned "GPT-6.2 Sol" = "gpt sol");
  check "unversioned size kept"
    (Tui_dialog.model_unversioned "gpt-oss-20b" = "gpt oss 20b");
  check "unversioned three-part version"
    (Tui_dialog.model_unversioned "Model 2.5.1" = "model");
  check "unversioned number before letter kept"
    (Tui_dialog.model_unversioned "A1.2B" = "a1 2b");
  check "unversioned trailing dot"
    (Tui_dialog.model_unversioned "Model 2." = "model")

(* --- connection summary (dialogs/integration summary(): a count
   past one, the label or $NAME for a single connection) --- *)

let () =
  check "summary none" (Connect.connection_summary [] = "");
  check "summary env"
    (Connect.connection_summary [ env_connection "OPENAI_API_KEY" ]
     = "$OPENAI_API_KEY");
  check "summary credential"
    (Connect.connection_summary [ credential "a" "Work key" ]
     = "Work key");
  check "summary two mixed"
    (Connect.connection_summary
       [ env_connection "X"; credential "a" "Work" ]
     = "2 connections");
  check "summary three"
    (Connect.connection_summary
       [ credential "a" "A"; credential "b" "B"; env_connection "X" ]
     = "3 connections")

(* --- connected toast (dialogs/integration connected(): the first
   new credential names who signed in, unless its label already
   starts with the integration name -- a bare prefix, no word
   boundary, case-sensitive) --- *)

let () =
  let toast before updated =
    Connect.connected_toast ~integration_name:"Anthropic" ~before_ids:before
      ~updated
  in
  let updated connections =
    Some (integration ~connections "anthropic" "Anthropic")
  in
  check "connected as first new"
    (toast [ "old" ]
       (updated [ credential "old" "Old"; credential "new" "work@x" ])
     = "Connected Anthropic as work@x");
  check "connected label prefix suppresses as"
    (toast [] (updated [ credential "new" "Anthropic2" ])
     = "Connected Anthropic");
  check "connected label case differs"
    (toast [] (updated [ credential "new" "anthropic key" ])
     = "Connected Anthropic as anthropic key");
  check "connected no new credential"
    (toast [ "a" ] (updated [ credential "a" "work@x" ])
     = "Connected Anthropic");
  check "connected integration gone"
    (toast [] None = "Connected Anthropic");
  check "connected env is not who"
    (toast [] (updated [ env_connection "ANTHROPIC_API_KEY" ])
     = "Connected Anthropic")

(* --- hasConnectedProvider (util/connected-provider.ts: any
   connection at all, or a non-deprecated model from a known
   provider other than opencode) --- *)

let () =
  let has integrations provider_ids models =
    Connect.has_connected_provider ~integrations ~provider_ids ~models
  in
  check "connected by env connection"
    (has
       [ integration ~connections:[ env_connection "X" ] "a" "A" ]
       [] []);
  check "opencode model alone is not connected"
    (not (has [] [ "opencode" ] [ ("opencode", "active") ]));
  check "deprecated other model is not connected"
    (not (has [] [ "openai" ] [ ("openai", "deprecated") ]));
  check "unknown provider model is not connected"
    (not (has [] [ "openai" ] [ ("mystery", "active") ]));
  check "known other model connects"
    (has [] [ "openai" ] [ ("openai", "") ]);
  check "suggested is the negation"
    (Connect.connect_suggested ~integrations:[] ~provider_ids:[]
       ~models:[])

(* --- Go finish picks (dialogs/go_upsell.rs first allowed model,
   valid(): the first credential connection carries no status;
   env connections do not count either way) --- *)

let () =
  check "first allowed go model skips global and deprecated"
    (Connect.first_allowed_go_model
       [
         ("opencode-go", "deepseek-v4-pro", false);
         ("opencode-go", "kimi", true);
         ("openai", "gpt", false);
         ("opencode-go", "glm", false);
       ]
     = Some ("opencode-go", "glm"));
  check "no allowed go model"
    (Connect.first_allowed_go_model
       [ ("opencode-go", "deepseek-flash", false) ]
     = None);
  let status = { Auth_models.message = "needs_auth"; url = None } in
  check "go valid first credential clean"
    (Connect.go_connect_valid
       (integration
          ~connections:
            [ env_connection ~status "X"; credential "a" "A" ]
          "opencode" "OpenCode"));
  check "go invalid first credential signed out"
    (not
       (Connect.go_connect_valid
          (integration
             ~connections:
               [ credential ~status "a" "A"; credential "b" "B" ]
             "opencode" "OpenCode")));
  check "go env only is not valid"
    (not
       (Connect.go_connect_valid
          (integration ~connections:[ env_connection "X" ] "opencode"
             "OpenCode")))

(* --- manage accounts identity edges (dialogs/integration
   adding()/shared/confirm title/remove toast: an empty identity
   still counts everywhere is_some() is read) --- *)

let () =
  let key = Auth_login.Key_method { label = Some "API key"; form = None } in
  let choices =
    Connect.choices
      [ integration ~methods:[ key ] "anthropic" "Anthropic" ]
  in
  let members connections =
    [ integration ~methods:[ key ] ~connections "anthropic" "Anthropic" ]
  in
  check "adding with no identity"
    (Connect.adding_account (members [ credential "a" "A" ]) choices);
  check "empty identity blocks adding"
    (not
       (Connect.adding_account
          (members [ credential ~identity:"" "a" "A" ])
          choices));
  check "no choices blocks adding"
    (not (Connect.adding_account (members []) []));
  check "shared identity reads duplicate row"
    (Connect.shared_identity
       (members
          [ credential "a" "A"; credential ~identity:"me@x" "a" "A2" ])
       "a"
     = Some "me@x");
  check "shared identity first wins"
    (Connect.shared_identity
       (members
          [
            credential ~identity:"first" "a" "A";
            credential ~identity:"second" "a" "A2";
          ])
       "a"
     = Some "first");
  let account identity : Connect.account =
    {
      member_id = "anthropic";
      credential_id = "a";
      label = "A";
      identity;
      status = None;
      active = true;
    }
  in
  check "confirm title empty identity signs out"
    (Connect.confirm_delete_title ~delete_shortcut:"ctrl+d"
       (account (Some ""))
     = "Press ctrl+d again to sign out of ");
  check "confirm title no identity"
    (Connect.confirm_delete_title ~delete_shortcut:"ctrl+d" (account None)
     = "Press ctrl+d again to confirm");
  check "disconnected toast empty identity"
    (Connect.disconnected_toast ~integration_name:"Anthropic"
       ~identity:(Some "")
     = "Signed out of  everywhere")

(* --- form validation order (crates/ui/src/form.rs validate():
   length before pattern before format before options; integer
   before bounds; min items before known options) --- *)

let () =
  let field ?(options = []) ?has_options ?custom ?min_length ?pattern
      ?format ?minimum ?min_items key field_type =
    Auth_login.form_field ~key ?min_length ?pattern ?format ?minimum
      ?min_items ~options ?has_options ?custom field_type
  in
  check "validate length before pattern"
    (Connect.form_validate_value
       (field ~min_length:5 ~pattern:"[" "k" "string")
       (Some (Json.String "ab"))
     = Some "Must be at least 5 characters");
  check "validate invalid pattern before format"
    (Connect.form_validate_value
       (field ~pattern:"[" ~format:"email" "k" "string")
       (Some (Json.String "not-an-email"))
     = Some "Invalid pattern: [");
  check "validate format before options"
    (Connect.form_validate_value
       (field ~format:"email" ~options:[ ("a@b.co", "A") ]
          ~has_options:true "k" "string")
       (Some (Json.String "nope"))
     = Some "Expected an email address");
  check "validate integer before minimum"
    (Connect.form_validate_value
       (field ~minimum:10. "k" "integer")
       (Some (Json.Number "2.5"))
     = Some "Expected an integer");
  check "validate min items before known"
    (Connect.form_validate_value
       (field ~min_items:2 ~options:[ ("a", "A") ] "k" "multiselect")
       (Some (Json.Array [ Json.String "zzz" ]))
     = Some "Select at least 2")

(* --- model dialog edges --- *)

let entry ?(provider_name = "") ?(name = "") ?(favorite = false)
    ?(free = false) ?recent_rank ?favorite_rank ?family
    ?(variants = []) ?(deprecated = false) provider_id model_id :
    Tui_dialog.model_entry =
  {
    Tui_dialog.provider_id;
    provider_name =
      (if provider_name = "" then provider_id else provider_name);
    model_id;
    name = (if name = "" then model_id else name);
    favorite;
    free;
    detail_text = None;
    recent_rank;
    favorite_rank;
    family;
    variants;
    facts_text = "";
    deprecated;
  }

let titles dialog =
  List.map
    (fun (item : Tui_dialog.item) -> item.title)
    (Tui_dialog.visible_options dialog)

let values dialog =
  List.map
    (fun (item : Tui_dialog.item) -> item.value)
    (Tui_dialog.visible_options dialog)

let () =
  (* ui/select.rs empty view: a non-empty filter reads the
     no-match text even when it is only whitespace and the
     discovering empty view is set; no filter reads the empty
     view (dialogs/model.rs empty_view). *)
  let dialog =
    Tui_dialog.model_dialog ~connected:true ~discovering:true
      ~integration_id:"anthropic" []
  in
  check "model discovering empty view"
    (Tui_dialog.empty_message dialog = "Loading models\u{2026}");
  check "model whitespace filter is no-match"
    (Tui_dialog.empty_message { dialog with Tui_dialog.filter = " " }
     = "No results found");
  let dialog = Tui_dialog.model_dialog ~connected:true [] in
  check "model empty catalog text"
    (Tui_dialog.empty_message dialog = "No items available")

let () =
  (* dialogs/model.rs collapsed(): the partition is on the
     category, so a provider literally named "Free" joins the
     Free group at the end; two providers sharing a category
     share one "+N more" row, each keeping its own newest. *)
  let dialog =
    Tui_dialog.model_dialog ~connected:true
      [
        entry ~provider_name:"Free" ~name:"Free One" "aaa" "one";
        entry ~provider_name:"Zulu" ~name:"Zulu One" "zzz" "one";
      ]
  in
  check "provider named Free sorts last" (titles dialog = [ "Zulu One"; "Free One" ]);
  let dialog =
    Tui_dialog.model_dialog ~connected:true
      [
        entry ~provider_name:"Same" ~name:"GPT-6.2" ~family:"gpt" "a"
          "gpt-6.2";
        entry ~provider_name:"Same" ~name:"GPT-6.1" ~family:"gpt" "a"
          "gpt-6.1";
        entry ~provider_name:"Same" ~name:"GPT-6.2" ~family:"gpt" "b"
          "gpt-6.2";
        entry ~provider_name:"Same" ~name:"GPT-6.1" ~family:"gpt" "b"
          "gpt-6.1";
      ]
  in
  check "shared category one more row"
    (titles dialog = [ "GPT-6.2"; "GPT-6.2"; "+2 more" ]);
  check "shared category more value"
    (values dialog = [ "a/gpt-6.2"; "b/gpt-6.2"; "Same/" ])

let () =
  (* dialogs/model.rs search: "provider/" with an empty model
     side lists that provider's models (tier 0 for all, then
     list order); a repeated variant word still names the
     variant for Enter. *)
  let dialog =
    Tui_dialog.model_dialog ~connected:true
      [
        entry ~provider_name:"Anthropic" ~name:"Claude High"
          ~variants:[ "high" ] "anthropic" "claude";
        entry ~provider_name:"Anthropic" ~name:"Claude Low"
          "anthropic" "claude-low";
        entry ~provider_name:"OpenAI" ~name:"GPT High"
          ~variants:[ "high" ] "openai" "gpt";
      ]
  in
  let dialog = { dialog with Tui_dialog.filter = "anthropic/" } in
  check "slash empty model side lists provider"
    (values dialog = [ "anthropic/claude"; "anthropic/claude-low" ]);
  let dialog =
    Tui_dialog.model_dialog ~connected:true
      [
        entry ~provider_name:"Anthropic" ~name:"Claude"
          ~variants:[ "high" ] "anthropic" "claude";
      ]
  in
  let dialog = { dialog with Tui_dialog.filter = "claude high" } in
  (match Tui_dialog.visible_options dialog with
   | [ item ] ->
       check "variant search picks variant"
         (item.Tui_dialog.picked_variant = Some "high")
   | _ -> failwith "par675: variant search one row")

let () =
  (* dialogs/free_models.rs search: favorites at open first, then
     fuzzy score, then server order -- recent order does not
     rank a search. *)
  let dialog =
    Tui_dialog.model_dialog ~connected:false
      [
        entry ~name:"Alpha Aaa" ~free:true ~recent_rank:1 "p" "aaa";
        entry ~name:"Alpha Bbb" ~free:true ~recent_rank:0 "p" "bbb";
      ]
  in
  check "free list recent first"
    (values dialog = [ "p/bbb"; "p/aaa" ]);
  let dialog = { dialog with Tui_dialog.filter = "alpha" } in
  check "free search ignores recent rank"
    (values dialog = [ "p/aaa"; "p/bbb" ])

(* --- connect dialog empty texts (dialogs/integration list and
   manage and method pickers; ui/select.rs no-match needs the
   filter rendered) --- *)

let () =
  let members = [ integration "anthropic" "Anthropic" ] in
  let dialog =
    Connect.accounts_dialog ~new_designs:true members []
  in
  check "accounts empty text"
    (Tui_dialog.empty_message dialog = "No items available");
  check "accounts filter no-match text"
    (Tui_dialog.empty_message { dialog with Tui_dialog.filter = "x" }
     = "No results found");
  let dialog =
    Connect.method_dialog ~new_designs:true
      (integration "anthropic" "Anthropic")
      []
  in
  check "method empty text new designs"
    (Tui_dialog.empty_message { dialog with Tui_dialog.filter = "x" }
     = "No items available");
  let dialog =
    Connect.method_dialog ~new_designs:false
      (integration "anthropic" "Anthropic")
      []
  in
  check "method filter legacy no-match"
    (Tui_dialog.empty_message { dialog with Tui_dialog.filter = "x" }
     = "No results found");
  let dialog = Connect.dialog ~new_designs:true [] in
  check "connect list empty text"
    (Tui_dialog.empty_message dialog = "No integrations available");
  check "connect list no-match text"
    (Tui_dialog.empty_message { dialog with Tui_dialog.filter = "x" }
     = "No integrations found")

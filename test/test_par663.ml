(* par663: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{settings,usage,mcp,
   stash,variant,agent,skill,theme_list,model,free_models}.rs,
   dialogs/integration/{mod,form}.rs, crates/local/src/
   model_pref.rs, and the TS twins packages/tui/src/component/
   dialog-{variant,agent,theme-list,model-free,integration}.tsx
   + model-options.tsx).

   The surfaces where the TS and cli-rs frontends disagree
   (variant/method-select renderFilter, the experiments
   registry) are already pinned to one side by earlier lines,
   and the rest matched; the probes below pin the edge
   behaviour verified along the way.

   One gap fixed at the end of this file: the Go connect
   finish reset the variant to the preferred one when the
   first allowed Go model was already the session's current
   model. dialogs/go_upsell.rs finish() selects through
   local.set, whose select_model (crates/tui/src/local.rs;
   context/local.tsx selectModel) keeps the current selection
   whole on a reselect, its variant normalized and filtered
   to the model's variants; only a different model goes
   through preferred(). The replica's go_finish always read
   preferred_variant -- the reselect rule the model dialog
   (par240/par443) and the cycle paths (par651) already kept,
   missing on the Go finish path. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par663: " ^ name)

let check_eq name expected actual =
  if expected <> actual then
    failwith
      (Printf.sprintf "par663: %s: expected %S got %S" name expected actual)

(* --- settings change/display (dialogs/settings.rs:680-743) --- *)

let setting id =
  List.find
    (fun s -> Tui_dialogs.setting_id s = id)
    Tui_dialogs.settings

let () =
  let verbosity = setting "session.verbosity" in
  (* current outside the choices reads as index -1: forward
     lands on the first choice, backward on the second-to-last,
     not the last *)
  check "settings unknown value forward is first"
    (Tui_dialogs.setting_change (Some (Tui_dialogs.SString "bogus"))
       verbosity 1
     = Some (Tui_dialogs.SString "low"));
  check "settings unknown value backward is second-to-last"
    (Tui_dialogs.setting_change (Some (Tui_dialogs.SString "bogus"))
       verbosity (-1)
     = Some (Tui_dialogs.SString "medium"));
  check "settings wrap forward"
    (Tui_dialogs.setting_change (Some (Tui_dialogs.SString "high"))
       verbosity 1
     = Some (Tui_dialogs.SString "low"));
  check "settings wrap backward"
    (Tui_dialogs.setting_change (Some (Tui_dialogs.SString "low"))
       verbosity (-1)
     = Some (Tui_dialogs.SString "high"));
  let speed = setting "scroll.speed" in
  (* a non-number stored value steps from NaN; Rust f64::max/min
     drop the NaN, so either direction lands on the minimum *)
  check "settings range non-number forward lands on min"
    (Tui_dialogs.setting_change (Some (Tui_dialogs.SString "x")) speed 1
     = Some (Tui_dialogs.SNumber 0.25));
  check "settings range non-number backward lands on min"
    (Tui_dialogs.setting_change (Some (Tui_dialogs.SBool true)) speed (-1)
     = Some (Tui_dialogs.SNumber 0.25));
  check "settings range clamped at max is unchanged"
    (Tui_dialogs.setting_change (Some (Tui_dialogs.SNumber 10.)) speed 1
     = None);
  check "settings range clamped at min is unchanged"
    (Tui_dialogs.setting_change (Some (Tui_dialogs.SNumber 0.25)) speed
       (-1)
     = None);
  check "settings range steps"
    (Tui_dialogs.setting_change (Some (Tui_dialogs.SNumber 3.)) speed 1
     = Some (Tui_dialogs.SNumber 3.25));
  let volume = setting "attention.volume" in
  check_eq "volume display rounds halves up" "40%"
    (Tui_dialogs.setting_display (Some (Tui_dialogs.SNumber 0.4)) volume);
  check_eq "volume display sub-half percent" "0%"
    (Tui_dialogs.setting_display (Some (Tui_dialogs.SNumber 0.004)) volume);
  check_eq "volume display negative sliver" "0%"
    (Tui_dialogs.setting_display (Some (Tui_dialogs.SNumber (-0.004)))
       volume);
  check_eq "volume display non-number" "NaN%"
    (Tui_dialogs.setting_display (Some (Tui_dialogs.SString "loud")) volume);
  let leader = setting "leader.timeout" in
  check_eq "leader display" "2500 ms"
    (Tui_dialogs.setting_display (Some (Tui_dialogs.SNumber 2500.)) leader);
  check_eq "leader display non-number" "NaN ms"
    (Tui_dialogs.setting_display (Some (Tui_dialogs.SBool false)) leader);
  let permissions = setting "session.permissions" in
  check_eq "settings label for known value" "auto accept"
    (Tui_dialogs.setting_display
       (Some (Tui_dialogs.SString "autoaccept")) permissions);
  check_eq "settings display unknown value is itself" "bogus"
    (Tui_dialogs.setting_display (Some (Tui_dialogs.SString "bogus"))
       permissions)

(* --- usage dollars/level/scope (dialogs/usage.rs:47-185) --- *)

let () =
  let dollars = Tui_util.format_dollars in
  check_eq "dollars zero" "$0" (dollars 0.);
  check_eq "dollars negative zero" "$0" (dollars (-0.));
  check_eq "dollars sub-cent" "<$0.01" (dollars 0.009);
  check_eq "dollars exactly a cent" "$0.01" (dollars 0.01);
  check_eq "dollars negative sub-cent rounds" "-$0.01" (dollars (-0.005));
  check_eq "dollars whole drops cents" "$5" (dollars 5.);
  check_eq "dollars half" "$5.50" (dollars 5.5);
  check_eq "dollars grouping carries" "$1,000.00" (dollars 999.999);
  check_eq "dollars grouping" "$1,234,567.89" (dollars 1234567.891);
  check_eq "dollars nan" "$NaN" (dollars Float.nan);
  check_eq "dollars inf" "$inf" (dollars Float.infinity);
  check_eq "dollars negative inf" "-$inf" (dollars Float.neg_infinity)

let usage_of ~left ~reached : Tui_screens.model_usage =
  {
    usage_left = left;
    usage_reached = reached;
    usage_resets_at = 0;
    usage_limits = [];
  }

let limited ~cost ~context : Tui_screens.limited_model =
  {
    limited_id = "m";
    limited_provider_id = "p";
    limited_cost_input = cost;
    limited_context = context;
  }

let () =
  (* one full-context request costs 2.0: left == request is low,
     not out; left == 3 * request is plenty *)
  let model = limited ~cost:[ 2. ] ~context:1_000_000 in
  let level left =
    Tui_screens.usage_level_of (usage_of ~left ~reached:false) model
  in
  check "usage level out below one request"
    (level 1.999 = Tui_screens.Usage_out);
  check "usage level low at exactly one request"
    (level 2. = Tui_screens.Usage_low);
  check "usage level plenty at exactly three requests"
    (level 6. = Tui_screens.Usage_plenty);
  check "usage level reached at zero"
    (level 0. = Tui_screens.Usage_reached);
  check "usage level reached flag wins over left"
    (Tui_screens.usage_level_of (usage_of ~left:100. ~reached:true) model
     = Tui_screens.Usage_reached);
  check "usage level no cost is plenty"
    (Tui_screens.usage_level_of (usage_of ~left:0.001 ~reached:false)
       (limited ~cost:[] ~context:1_000_000)
     = Tui_screens.Usage_plenty)

let budget ?(scope = "combined") ?(per = "set") ?(coverage = "models")
    ?(models = []) ?(vendors = []) ?price ?(shared = false) ?(limit = 10.)
    ?(spent = 0.) ?(resets_at = 0) () : Usage_limits.budget =
  {
    id = "b";
    limit;
    spent;
    scope;
    per;
    coverage;
    models;
    vendors;
    input_price_at_least = price;
    picked = false;
    shared;
    resets_at;
  }

let budget_model name : Usage_limits.budget_model =
  { provider_id = "p"; model_id = "m"; name; spent = None }

let () =
  let scope = Tui_screens.limit_scope in
  check_eq "scope each per-model" "Only you"
    (scope (budget ~scope:"each" ~per:"model" ()) None);
  check_eq "scope shared workspace all models"
    "Everyone in Acme \xc2\xb7 All models"
    (scope (budget ~shared:true ~coverage:"all" ()) (Some "Acme"));
  check_eq "scope shared unnamed workspace"
    "Everyone in the workspace \xc2\xb7 All models"
    (scope (budget ~shared:true ~coverage:"all" ()) None);
  check_eq "scope vendors and price"
    "You and others \xc2\xb7 A and B models over $3 per 1M"
    (scope (budget ~vendors:[ "A"; "B" ] ~price:3. ()) None);
  check_eq "scope three vendors oxford list"
    "You and others \xc2\xb7 All A, B, and C models"
    (scope (budget ~vendors:[ "A"; "B"; "C" ] ()) None);
  check_eq "scope model names over three"
    "You and others \xc2\xb7 a, b, c +1 more"
    (scope
       (budget
          ~models:
            [
              budget_model "a";
              budget_model "b";
              budget_model "c";
              budget_model "d";
            ]
          ())
       None);
  check_eq "scope model names two" "You and others \xc2\xb7 a, b"
    (scope (budget ~models:[ budget_model "a"; budget_model "b" ] ()) None)

let info budgets : Usage_limits.info =
  {
    workspace_id = "w";
    workspace_name = None;
    usage_url = "";
    go = None;
    budgets;
  }

let () =
  let model = limited ~cost:[ 2. ] ~context:1000 in
  (* free models have no usage, whatever the budgets say *)
  check "usage free model none"
    (Tui_screens.model_usage_of
       (info [ budget ~coverage:"all" () ])
       (limited ~cost:[ 0.; 0. ] ~context:1000)
       (Some ("opencode", Some "opencode"))
     = None);
  (* an all-models budget only applies through Console, and Go
     bills its own allowance *)
  check "usage all-models via console"
    (Tui_screens.model_usage_of
       (info [ budget ~coverage:"all" ~spent:4. () ])
       model
       (Some ("opencode", Some "opencode"))
     <> None);
  check "usage all-models not via go"
    (Tui_screens.model_usage_of
       (info [ budget ~coverage:"all" ~spent:4. () ])
       model
       (Some ("opencode-go", Some "opencode"))
     = None);
  check "usage all-models not via other provider"
    (Tui_screens.model_usage_of
       (info [ budget ~coverage:"all" ~spent:4. () ])
       model
       (Some ("anthropic", Some "anthropic"))
     = None);
  (* resets_at is the earliest across every limit, while left
     comes from the binding (smallest-left) one *)
  let usage =
    Tui_screens.model_usage_of
      (info
         [
           budget ~coverage:"all" ~limit:10. ~spent:9. ~resets_at:999 ();
           budget ~coverage:"all" ~limit:100. ~spent:0. ~resets_at:111 ();
         ])
      model
      (Some ("opencode", Some "opencode"))
  in
  (match usage with
   | Some usage ->
       check "usage left is binding" (usage.usage_left = 1.);
       check "usage resets is earliest" (usage.usage_resets_at = 111);
       check "usage not reached" (not usage.usage_reached)
   | None -> failwith "par663: expected usage");
  (* per-model budget: a missing entry spent reads as 0 *)
  let usage =
    Tui_screens.model_usage_of
      (info
         [
           budget ~per:"model" ~limit:10. ~spent:9.
             ~models:[ budget_model "M" ] ();
         ])
      model None
  in
  match usage with
  | Some usage -> check "usage per-model missing spent is zero"
        (usage.usage_left = 10.)
  | None -> failwith "par663: expected per-model usage"

(* --- model preference (crates/local/src/model_pref.rs) --- *)

let pref_model provider_id model_id : Model_preference.model =
  { provider_id; model_id }

let () =
  (* recent dedupes by the joined key, so the key twins
     "a/b"+"c" and "a"+"b/c" share one slot *)
  let recent =
    Model_preference.recent_models (pref_model "a/b" "c")
      [ pref_model "a" "b/c"; pref_model "x" "y" ]
  in
  check "recent dedupes by joined key"
    (recent = [ pref_model "a/b" "c"; pref_model "x" "y" ]);
  let many =
    List.init 15 (fun i -> pref_model "p" (string_of_int i))
  in
  let recent = Model_preference.recent_models (pref_model "new" "m") many in
  check "recent caps at ten" (List.length recent = 10);
  check "recent newest first"
    (List.hd recent = pref_model "new" "m");
  check "favorite enable prepends and dedupes by key"
    (Model_preference.favorite_models (pref_model "a" "b/c")
       [ pref_model "a/b" "c"; pref_model "x" "y" ]
       true
     = [ pref_model "a" "b/c"; pref_model "x" "y" ]);
  check "favorite disable removes by key"
    (Model_preference.favorite_models (pref_model "a" "b/c")
       [ pref_model "a/b" "c"; pref_model "x" "y" ]
       false
     = [ pref_model "x" "y" ]);
  (* decode drops empty ids and empty variant keys/values, but
     keeps duplicate model entries *)
  let json =
    match
      Json.parse
        {|{"recent":[{"providerID":"","modelID":"m"},{"providerID":"p","modelID":"m"},{"providerID":"p","modelID":"m"}],"favorite":"nope","variant":{"":"high","p/m":"","p/n":"low"}}|}
    with
    | Ok json -> json
    | Error _ -> failwith "par663: json"
  in
  let pref = Model_preference.decode json in
  check "decode keeps duplicates, drops empty ids"
    (pref.recent = [ pref_model "p" "m"; pref_model "p" "m" ]);
  check "decode non-array favorite is empty" (pref.favorite = []);
  check "decode drops empty variant key and value"
    (pref.variant = [ ("p/n", "low") ]);
  (* saving an empty variant removes the entry (the write
     re-sanitizes); saving none stores "default", which
     resolves back to none *)
  let path = Filename.temp_file "par663-model" ".json" in
  Model_preference.save_variant ~path (pref_model "p" "a") (Some "high");
  check "saved variant resolves"
    (Model_preference.resolve_variant (Model_preference.load ~path ())
       (pref_model "p" "a")
     = Some "high");
  Model_preference.save_variant ~path (pref_model "p" "a") (Some "");
  check "saving empty variant removes it"
    ((Model_preference.load ~path ()).variant = []);
  Model_preference.save_variant ~path (pref_model "p" "a") None;
  let pref = Model_preference.load ~path () in
  check "saving none stores default"
    (pref.variant = [ ("p/a", "default") ]);
  check "default resolves to none"
    (Model_preference.resolve_variant pref (pref_model "p" "a") = None);
  Sys.remove path

(* --- connect list rows (dialogs/integration/mod.rs) --- *)

let credential ?status ?identity id label : Auth_models.connection =
  Auth_models.Credential_connection
    { id; label; method_name = "key"; status; identity }

let key_method = Auth_login.Key_method { label = None; form = None }

let integration ?metadata_source ?experimental_status ~id ~name
    ?(methods = [ key_method ]) connections =
  Connect.integration ?metadata_source ?experimental_status ~id ~name
    ~methods ~connections ()

let row_ids rows = List.map (fun (row : Connect.row) -> row.value) rows

let () =
  (* OpenCode Go is listed only with a saved credential; an env
     connection does not count *)
  let go_env =
    integration ~id:"opencode-go" ~name:"OpenCode Go"
      [ Auth_models.Env_connection { name = "OPENCODE_GO_KEY"; status = None } ]
  in
  let zen = integration ~id:"opencode" ~name:"OpenCode Zen" [] in
  check "go hidden with env only"
    (row_ids (Connect.rows [ go_env; zen ]) = [ "opencode" ]);
  let go_key =
    integration ~id:"opencode-go" ~name:"OpenCode Go"
      [ credential "c1" "Go key" ]
  in
  check "go listed after zen with credential"
    (row_ids (Connect.rows [ go_key; zen ]) = [ "opencode"; "opencode-go" ]);
  (* claude-agent hides under anthropic when both exist, and
     the anthropic row searches by the member's id and name *)
  let anthropic = integration ~id:"anthropic" ~name:"Anthropic" [] in
  let claude =
    integration ~id:"claude-agent" ~name:"Claude Agent"
      [ credential "c2" "Claude login" ]
  in
  let rows = Connect.rows [ claude; anthropic ] in
  check "claude-agent hidden under anthropic" (row_ids rows = [ "anthropic" ]);
  (match rows with
   | [ row ] ->
       check "anthropic search text names member"
         (row.search_text = "anthropic claude-agent Claude Agent");
       check "member credential makes row manage"
         (row.action = `Manage);
       check_eq "member credential summary" "Claude login"
         (Option.value row.footer ~default:"");
       check "connected row gutter check" row.gutter_check
   | _ -> failwith "par663: expected one row");
  check "claude-agent listed alone"
    (row_ids (Connect.rows [ claude ]) = [ "claude-agent" ]);
  (* no methods and no credentials: environment-only, disabled;
     an env connection still summaries and checks *)
  let env_only =
    integration ~id:"svc" ~name:"Service" ~methods:[]
      [ Auth_models.Env_connection { name = "SVC_KEY"; status = None } ]
  in
  (match Connect.rows [ env_only ] with
   | [ row ] ->
       check "env-only description"
         (row.description = Some "Environment only");
       check "env-only disabled" row.disabled;
       check_eq "env summary" "$SVC_KEY"
         (Option.value row.footer ~default:"");
       check "env row gutter check" row.gutter_check;
       check "env row category" (row.category = "Services")
   | _ -> failwith "par663: expected env row");
  (* a status on the first connection (or the integration
     itself) replaces the summary with sign-in required and
     drops the check *)
  let status : Auth_models.status = { message = "expired"; url = None } in
  let signed_out =
    integration ~id:"svc" ~name:"Service"
      [ credential ~status "c3" "Old key" ]
  in
  (match Connect.rows [ signed_out ] with
   | [ row ] ->
       check_eq "signed-out footer" Connect.sign_in_required
         (Option.value row.footer ~default:"");
       check "signed-out footer warning" row.footer_warning;
       check "signed-out no gutter check" (not row.gutter_check)
   | _ -> failwith "par663: expected signed-out row");
  let experimental =
    integration ~id:"svc" ~name:"Service" ~experimental_status:status []
  in
  (match Connect.rows [ experimental ] with
   | [ row ] ->
       check_eq "experimental status footer" Connect.sign_in_required
         (Option.value row.footer ~default:"")
   | _ -> failwith "par663: expected experimental row");
  check_eq "summary counts connections" "2 connections"
    (Connect.connection_summary
       [ credential "a" "A"; credential "b" "B" ]);
  check_eq "summary single label" "A"
    (Connect.connection_summary [ credential "a" "A" ]);
  check_eq "summary empty" "" (Connect.connection_summary [])

(* --- MCP dialog + status (dialogs/mcp.rs, status.rs) --- *)

let mcp ?error ?integration_id name status : Tui_dialogs.mcp_server =
  { name; status; error; integration_id }

let () =
  check_eq "mcp label unknown is disabled" "Disabled \xe2\x97\x8b"
    (Tui_dialogs.mcp_status_label ~loading:false (mcp "s" "weird"));
  check_eq "mcp label pending" "Connecting \xe2\x80\xa6"
    (Tui_dialogs.mcp_status_label ~loading:false (mcp "s" "pending"));
  check_eq "mcp label loading overrides connected" "Connecting \xe2\x80\xa6"
    (Tui_dialogs.mcp_status_label ~loading:true (mcp "s" "connected"));
  check "mcp toggle title pending is connect"
    (Tui_dialogs.mcp_toggle_title (Some (mcp "s" "pending")) = "connect");
  check "mcp toggle title none is connect"
    (Tui_dialogs.mcp_toggle_title None = "connect");
  check "mcp toggle title failed is retry"
    (Tui_dialogs.mcp_toggle_title (Some (mcp "s" "failed")) = "retry");
  check "mcp select needs-auth without integration is detail"
    (match
       Tui_dialogs.mcp_select [ mcp "s" "needs_auth" ] "s"
     with
     | Tui_dialogs.Mcp_detail _ -> true
     | _ -> false);
  check "mcp select needs-auth with integration signs in"
    (Tui_dialogs.mcp_select
       [ mcp ~integration_id:"svc" "s" "needs_auth" ]
       "s"
     = Tui_dialogs.Mcp_sign_in "svc");
  check "mcp select connected is nothing"
    (Tui_dialogs.mcp_select [ mcp "s" "connected" ] "s"
     = Tui_dialogs.Mcp_nothing);
  check "mcp footer failed offers view error"
    (Tui_dialogs.mcp_footer_actions [ mcp "s" "failed" ] (Some "s")
     = [ ("retry", "space"); ("view error", "enter") ]);
  check "mcp footer needs-auth integration has no view error"
    (Tui_dialogs.mcp_footer_actions
       [ mcp ~integration_id:"svc" "s" "needs_auth" ]
       (Some "s")
     = [ ("sign in", "space") ]);
  check "mcp footer unbound toggle keeps view error"
    (Tui_dialogs.mcp_footer_actions ~toggle_key:None [ mcp "s" "failed" ]
       (Some "s")
     = [ ("view error", "enter") ]);
  check "mcp footer no focus is connect"
    (Tui_dialogs.mcp_footer_actions [ mcp "s" "failed" ] None
     = [ ("connect", "space") ]);
  check_eq "status detail pending is raw" "pending"
    (Tui_dialogs.status_detail (mcp "s" "pending"));
  check_eq "status detail unknown is raw" "weird"
    (Tui_dialogs.status_detail (mcp "s" "weird"));
  check_eq "status detail failed without error" ""
    (Tui_dialogs.status_detail (mcp "s" "failed"))

(* --- stash (dialogs/stash.rs) --- *)

let () =
  let now = 1_000_000_000_000. in
  let ago seconds =
    Tui_screens.stash_relative_time ~now_ms:now
      ~datetime:(fun _ -> "DATE")
      (now -. (seconds *. 1000.))
  in
  check_eq "stash just now" "just now" (ago 59.9);
  check_eq "stash one minute" "1m ago" (ago 60.);
  check_eq "stash 59 minutes" "59m ago" (ago (59. *. 60.));
  check_eq "stash one hour" "1h ago" (ago 3600.);
  check_eq "stash 23 hours" "23h ago" (ago (23. *. 3600.));
  check_eq "stash one day" "1d ago" (ago 86400.);
  check_eq "stash six days" "6d ago" (ago (6. *. 86400.));
  check_eq "stash seven days is datetime" "DATE" (ago (7. *. 86400.));
  check_eq "stash future is just now" "just now" (ago (-3600.));
  check_eq "stash preview first line trimmed" "hello"
    (Tui_screens.stash_preview "  hello  \nworld");
  check_eq "stash preview truncates at fifty"
    (String.make 49 'a' ^ "\xe2\x80\xa6")
    (Tui_screens.stash_preview (String.make 51 'a'));
  check "stash line count"
    (Tui_screens.stash_line_count "a\nb\n" = 3)

(* --- variant / agent / skill / theme dialogs --- *)

let titles dialog =
  List.map (fun (item : Tui_dialog.item) -> item.title) dialog.Tui_dialog.options

let values dialog =
  List.map (fun (item : Tui_dialog.item) -> item.value) dialog.Tui_dialog.options

let () =
  let dialog =
    Tui_dialogs.variant_dialog [ "default"; "low"; "default"; "high" ]
  in
  check "variant default first, duplicates dropped from list"
    (values dialog = [ "default"; "low"; "high" ]);
  check "variant titles" (titles dialog = [ "Default"; "low"; "high" ]);
  check "variant no current selects default" (dialog.selected = 0);
  check "variant flat" dialog.flat;
  check "variant value default is none"
    (Tui_dialogs.variant_value "default" = None);
  check "variant value named"
    (Tui_dialogs.variant_value "high" = Some "high");
  let dialog =
    Tui_dialog.agent_dialog ~current:"plan"
      [ ("build", Some "Builds"); ("plan", None) ]
  in
  check_eq "agent title" "Select agent" dialog.title;
  check_eq "agent placeholder" "Search agents" dialog.title_placeholder;
  check "agent current selected" (dialog.selected = 1);
  check "agent search in title" dialog.search_in_title;
  let dialog =
    Tui_dialogs.skill_dialog
      (Tui_dialogs.Loaded
         [
           {
             id = "a";
             skill_name = "alpha";
             description = Some "  one\n two\t three ";
           };
           { id = "b"; skill_name = "b"; description = Some "   " };
         ])
  in
  check "skill titles padded to widest"
    (titles dialog = [ "alpha"; "b    " ]);
  (match dialog.options with
   | [ first; second ] ->
       check "skill description collapsed"
         (first.description = Some "one two three");
       check "skill empty description dropped" (second.description = None)
   | _ -> failwith "par663: expected skill options");
  check "skill loaded unlocked with filter"
    ((not dialog.locked) && dialog.render_filter);
  check "skill large" (dialog.size = Tui_dialog.Large);
  let dialog = Tui_dialogs.skill_dialog Tui_dialogs.Loading in
  check "skill loading locked without filter"
    (dialog.locked && not dialog.render_filter);
  check "skill loading empty view"
    (dialog.empty_view = Some "Loading skills\xe2\x80\xa6");
  let dialog = Tui_dialogs.skill_dialog (Tui_dialogs.Failed "boom") in
  check "skill failed empty view"
    (dialog.empty_view
     = Some "Could not load skills\nboom\nClose and reopen Skills to try again.");
  (* theme names sort by lowercase key, stable for ties *)
  check "theme sort lowercase stable"
    (Fuzzy.sort_lowercase [ "b"; "A"; "a"; "Beta"; "alpha" ]
     = [ "A"; "a"; "alpha"; "b"; "Beta" ])

(* --- connect form values (dialogs/integration/form.rs) --- *)

let () =
  check "boolean options default false puts no first"
    (Connect.boolean_options ~default:(Some (Json.Bool false))
     = [ ("No", false); ("Yes", true) ]);
  check "boolean options default true puts yes first"
    (Connect.boolean_options ~default:(Some (Json.Bool true))
     = [ ("Yes", true); ("No", false) ]);
  check "boolean options no default puts yes first"
    (Connect.boolean_options ~default:None
     = [ ("Yes", true); ("No", false) ]);
  let text_field = Auth_login.form_field ~key:"k" "string" in
  let required_text =
    Auth_login.form_field ~key:"k" ~required:true "string"
  in
  let number_field = Auth_login.form_field ~key:"n" "number" in
  let required_number =
    Auth_login.form_field ~key:"n" ~required:true "number"
  in
  check "form text trims"
    (Connect.form_text_value text_field "  hi  "
     = Some (Json.String "hi"));
  check "form empty optional text is skipped"
    (Connect.form_text_value text_field "   " = None);
  check "form empty required text is empty string"
    (Connect.form_text_value required_text ""
     = Some (Json.String ""));
  check "form number canonicalizes"
    (Connect.form_text_value number_field " 01 "
     = Some (Json.Number "1"));
  check "form empty required number is zero"
    (Connect.form_text_value required_number ""
     = Some (Json.Number "0"));
  check "form unparseable number stays text for validation"
    (Connect.form_text_value number_field "abc"
     = Some (Json.String "abc"));
  check "form external finished needs opened"
    (Connect.external_finished_enabled ~opened:true
     && not (Connect.external_finished_enabled ~opened:false));
  check_eq "open link title" "Open link"
    (Connect.open_link_title ~opened:false);
  check_eq "open link again title" "Open link again"
    (Connect.open_link_title ~opened:true);
  (* oauth device code: [A-Z0-9]{4}-[A-Z0-9]{4,5}, leftmost *)
  check "oauth code five tail"
    (Connect.oauth_code "enter R283-GOUEO now" = Some "R283-GOUEO");
  check "oauth code four tail"
    (Connect.oauth_code "enter R283-GOUE now" = Some "R283-GOUE");
  check "oauth code tail capped at five"
    (Connect.oauth_code "R283-GOUEOX" = Some "R283-GOUEO");
  check "oauth code lowercase is not a code"
    (Connect.oauth_code "r283-goueo" = None);
  check "oauth code short tail is not a code"
    (Connect.oauth_code "R283-GOU x" = None)

(* --- Go connect finish reselect (dialogs/go_upsell.rs) --- *)

(* preferred_variant reads model.json from disk: keep it empty so
   only the config fallback below can name a variant *)
let () =
  let home = Filename.temp_file "par663" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  Unix.putenv "HOME" home;
  Unix.putenv "XDG_STATE_HOME" (Filename.concat home "state");
  Unix.putenv "XDG_CONFIG_HOME" (Filename.concat home "config");
  Unix.putenv "XDG_DATA_HOME" (Filename.concat home "data")

let go_entry ?(variants = [ "low"; "high" ]) provider_id model_id :
    Tui_dialog.model_entry =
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
    variants;
    facts_text = "";
    deprecated = false;
  }

(* the first allowed Go model is opencode-go/glm-5: the
   global-region deepseek-v4-pro ahead of it is skipped *)
let go_models =
  [
    go_entry ~variants:[] "opencode" "free-1";
    go_entry "opencode-go" "deepseek-v4-pro";
    go_entry "opencode-go" "glm-5";
  ]

(* the config fallback prefers "low" for glm-5, so a preferred
   read is visible as a reset from "high" *)
let go_state ?(provider = "opencode-go") ?(model = "glm-5")
    ?(variant_current = Some "high") () =
  let session = Session.create_new ~title:"Alpha" () in
  let tui =
    Tui.create ~agent:"build" ~model ~provider ~directory:"/tmp/proj"
      ~color_enabled:false session
  in
  let config_model =
    Model_ref.make ~provider_id:"opencode-go" ~model_id:"glm-5"
      ~variant:"low" ()
  in
  Tui_app.create ~width:120 ~height:36 ~models:go_models ~config_model
    ~variants:[ "low"; "high" ] ?variant_current tui

let go_variant_of state = (Tui_app.tui state).Tui.variant

let go_model_of state =
  let tui = Tui_app.tui state in
  (tui.Tui.provider, tui.Tui.model)

let () =
  (* already on the first allowed Go model: variant kept *)
  let state = Tui_app.go_finish (go_state ()) in
  check "finish lands on the first allowed go model"
    (go_model_of state = ("opencode-go", "glm-5"));
  check "finish reselect keeps variant"
    (go_variant_of state = Some "high");
  (* the kept variant is the current selection's, normalized
     and filtered: a stale or "default" current variant stays
     none instead of falling back to the preferred one *)
  let state =
    Tui_app.go_finish (go_state ~variant_current:(Some "gone") ())
  in
  check "finish stale variant stays none" (go_variant_of state = None);
  let state =
    Tui_app.go_finish (go_state ~variant_current:(Some "default") ())
  in
  check "finish default variant stays none" (go_variant_of state = None);
  let state = Tui_app.go_finish (go_state ~variant_current:None ()) in
  check "finish no variant stays none" (go_variant_of state = None);
  (* a different current model still reads the preferred
     variant, the free model that hit the limit included *)
  let state =
    Tui_app.go_finish (go_state ~provider:"opencode" ~model:"free-1" ())
  in
  check "finish from free model lands on go model"
    (go_model_of state = ("opencode-go", "glm-5"));
  check "finish different model preferred variant"
    (go_variant_of state = Some "low");
  (* on a skipped global-region Go model: also a different
     model, so preferred applies *)
  let state = Tui_app.go_finish (go_state ~model:"deepseek-v4-pro" ()) in
  check "finish global-region current moves to first allowed"
    (go_model_of state = ("opencode-go", "glm-5"));
  check "finish global-region current preferred variant"
    (go_variant_of state = Some "low")

let () = print_endline "test_par663 ok"

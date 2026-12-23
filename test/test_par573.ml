(* par573: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/{context,limit,mcp,todo,footer}.tsx,
   routes/session/{sidebar,form}.tsx, util/{diff,form,todo,
   session,usage-limits}.ts, feature-plugins/system/
   diff-viewer{,-file-tree,-file-menu,-image}.tsx +
   diff-viewer-file-tree-utils.ts, component/patch-diff.tsx,
   mini/{form,variant,catalog,session,permission,prompt,
   scrollback}.shared.ts, mini/{footer.form,footer.width,mono,
   splash,verbosity,turn-summary}.ts(x), and the cli-rs
   mini footers/form.rs + tui routes/session/form.rs twins).

   Gap fixed: submitting the mini form from its review tab
   reported the session form's bare validation error (and its
   "External action must be acknowledged: ..." wording), while
   mini formValidate (form.shared.ts, cli-rs invalid()) prefixes
   the field label -- "Name: Answer required" -- and reads
   "Acknowledge <label>" for an external field.  The mini review
   Enter now runs that validation before delegating the submit.
   The rest pins edge semantics probed in this lane that earlier
   lines did not pin (TS/cli-rs divergences settled by earlier
   lanes -- empty description/message rows, mono ballot-box,
   deleted-image fallback, formUnsupported check order -- left
   as they stand). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par573: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let any_line needle lines = List.exists (fun line -> contains line needle) lines

(* --- sidebar context (context.tsx): percent 0 and cache 0%
       still paint (the Shows test undefined, not truthiness),
       a cold start replaces the cache percent text outright,
       and the subagents row nests under a positive cost, so it
       never shows alone --- *)

let () =
  let open Tui_sidebar in
  let lines =
    context_section ~width:42
      (create_sidebar ~color_enabled:false ~tokens:100 ~percent:0
         ~cached_percent:"0" ())
  in
  check "context zero percent and cache"
    (any_line "100 tokens" lines && any_line "0% used" lines
     && any_line "0% cached" lines
     && not (any_line "spent" lines));
  let lines =
    context_section ~width:42
      (create_sidebar ~color_enabled:false ~tokens:100
         ~cached_percent:"42" ~cold_start:true ~cost:5.
         ~subagent_cost:2. ())
  in
  check "context cold start replaces cache text"
    (any_line "cold start" lines
     && not (any_line "42% cached" lines)
     && any_line "$5.00 spent" lines
     && any_line "$2.00 subagents" lines);
  check "context subagent alone hidden"
    (context_section ~width:42
       (create_sidebar ~color_enabled:false ~subagent_cost:2. ())
     = []);
  let lines =
    context_section ~width:42
      (create_sidebar ~color_enabled:false ~tokens:100 ~cost:(-1.)
         ~subagent_cost:2. ())
  in
  check "context negative cost hides spent and subagents"
    (any_line "100 tokens" lines
     && not (any_line "spent" lines)
     && not (any_line "subagents" lines))

(* --- sidebar todo (todo.tsx + todo-item.tsx): the content
       wraps as word text, so embedded newlines keep their
       blank line and continuation rows indent past the
       marker --- *)

let () =
  let open Tui_sidebar in
  let lines =
    todo_section ~width:42
      (create_sidebar ~color_enabled:false
         ~todos:[ { content = "a\n\nb"; status = Pending } ]
         ())
  in
  check "todo newline blank line kept"
    (List.length lines = 4 && any_line "[ ] a" lines
     && any_line "    b" lines)

(* --- sidebar limit (limit.tsx, util/usage-limits.ts): a
       coverage=all budget never falls through to its model
       entries off Console, a per-model entry without spend
       reads zero spent, a NaN left is plenty (every comparison
       is false), and limitScope keeps an empty workspace name,
       a $0 price floor, exactly three model names, and the
       per-model who-only form even for coverage=all --- *)

let budget ?(limit = 10.) ?(spent = 0.) ?(scope = "combined")
    ?(per = "set") ?(coverage = "models") ?(models = [])
    ?(vendors = []) ?input_price_at_least ?(shared = false)
    ?(resets_at = 1000) id : Usage_limits.budget =
  {
    id;
    limit;
    spent;
    scope;
    per;
    coverage;
    models;
    vendors;
    input_price_at_least;
    picked = false;
    shared;
    resets_at;
  }

let budget_model ?spent provider_id model_id name :
    Usage_limits.budget_model =
  { provider_id; model_id; name; spent }

let usage_info budgets : Usage_limits.info =
  {
    workspace_id = "ws";
    workspace_name = None;
    usage_url = "";
    go = None;
    budgets;
  }

let limited : Tui_screens.limited_model =
  {
    limited_id = "m1";
    limited_provider_id = "prov";
    limited_cost_input = [ 2. ];
    limited_context = 1_000_000;
  }

let () =
  let entry = budget_model "prov" "m1" "Model One" in
  check "usage all coverage ignores entries off console"
    (Tui_screens.model_usage_of
       (usage_info [ budget ~coverage:"all" ~models:[ entry ] "all" ])
       limited
       (Some ("opencode-go", Some "opencode"))
     = None);
  (match
     Tui_screens.model_usage_of
       (usage_info
          [ budget ~per:"model" ~spent:9. ~models:[ entry ] "a" ])
       limited None
   with
   | Some usage ->
       check "usage per-model missing spend is zero"
         (usage.usage_left = 10. && not usage.usage_reached)
   | None -> check "usage per-model missing spend is zero" false);
  let nan_usage : Tui_screens.model_usage =
    {
      usage_left = Float.nan;
      usage_reached = false;
      usage_resets_at = 0;
      usage_limits = [];
    }
  in
  check "usage level nan left is plenty"
    (Tui_screens.usage_level_of nan_usage limited
     = Tui_screens.Usage_plenty);
  let scope = Tui_screens.limit_scope in
  check "scope empty workspace name kept"
    (scope (budget ~coverage:"all" ~shared:true "x") (Some "")
     = "Everyone in  \u{b7} All models");
  check "scope zero price floor"
    (scope (budget ~input_price_at_least:0. "x") None
     = "You and others \u{b7} Models over $0 per 1M");
  let three =
    List.map
      (fun name -> budget_model "prov" name name)
      [ "One"; "Two"; "Three" ]
  in
  check "scope exactly three names"
    (scope (budget ~models:three "x") None
     = "You and others \u{b7} One, Two, Three");
  check "scope per-model who only even when all"
    (scope
       (budget ~scope:"each" ~per:"model" ~coverage:"all" "x")
       None
     = "Only you")

(* --- diff (diff-viewer.tsx jumpRelativeHunk, patch-diff
       split view): a hunk exactly at contentTop is skipped by
       both directions (strict > and <), a stale selected hunk
       falls back to the scan, and split rows pair interleaved
       +/- runs in order while ---/+++ file headers span the
       full width --- *)

let () =
  let anchors = [ (0, 0, 10); (0, 1, 12); (1, 0, 20) ] in
  check "jump hunk skips content top both ways"
    (Tui_feature.jump_hunk ~anchors ~selected:None ~scroll_top:10 1
     = Some (1, 0, 20)
     && Tui_feature.jump_hunk ~anchors ~selected:None ~scroll_top:10
          (-1)
        = Some (0, 0, 10));
  check "jump hunk stale selection scans"
    (Tui_feature.jump_hunk ~anchors
       ~selected:(Some (0, 1, 9)) ~scroll_top:10 1
     = Some (1, 0, 20));
  let pad text = text ^ String.make (10 - String.length text) ' ' in
  check "split diff interleaved run and headers"
    (Tui_feature.split_diff_lines ~width:23
       [
         "--- a/f";
         "+++ b/f";
         "@@ -1,2 +1,2 @@";
         "-old";
         "+new";
         "+extra";
         " ctx";
         "\\ No newline at end of file";
       ]
     = [
         "--- a/f";
         "+++ b/f";
         "@@ -1,2 +1,2 @@";
         pad "-old" ^ " \u{2502} " ^ pad "+new";
         pad "" ^ " \u{2502} " ^ pad "+extra";
         pad "ctx" ^ " \u{2502} " ^ pad "ctx";
         "\\ No newline at end of file";
       ])

(* --- mini mono/statusline/splash (mono.ts, footer.width.ts,
       splash.ts): monoPrefix rewrites only the first glyph,
       a zero questions head still keys monoToolText, the
       statusline identity truncates only past cells+ellipsis,
       and entry splash paths join on the detail's own slash
       while a slash-only detail is its own leaf --- *)

let () =
  let sep = " \u{b7} " in
  check "mono prefix first glyph only"
    (Mini.mono_prefix "\u{2192}\u{2192} go" true
     = "->\u{2192} go"
     && Mini.mono_prefix "\u{2022} go" true = "\u{2022} go");
  check "mono tool zero questions"
    (Mini.mono_tool_text ("0 questions" ^ sep ^ "done") true
     = "0 questions - done"
     && Mini.mono_tool_text ("1 question" ^ sep ^ "done") true
        = "1 question" ^ sep ^ "done");
  let identity_text ~mono ~width name =
    Mini.statusline_text ~mono
      (Mini.footer_statusline_policy ~width ~mono
         ~model:(name, None) ())
  in
  check "statusline identity mono threshold"
    (identity_text ~mono:true ~width:11 "abcdefghijk"
     = "abcdefghijk"
     && identity_text ~mono:true ~width:11 "abcdefghijkl"
        = "abcdefgh...");
  check "statusline identity non-mono threshold"
    (identity_text ~mono:false ~width:9 "abcdefghi" = "abcdefghi"
     && identity_text ~mono:false ~width:9 "abcdefghij"
        = "abcdefgh\u{2026}");
  check "entry splash mixed slash paths"
    (Mini.entry_splash_layout ~width:21 ~version:""
       ~detail:"long/a\\b" ~mono:true
     = ("[O] oc mini", " - ...\\a\\b"));
  check "entry splash slash-only detail is leaf"
    (Mini.entry_splash_layout ~width:17 ~version:"1" ~detail:"///"
       ~mono:true
     = ("[O] oc mini", " - ///"))

(* --- form validation order (util/form.ts formValidateValue):
       length before pattern before format before options for
       strings, item bounds before option membership for
       multiselect, integer before minimum for numbers --- *)

let () =
  let open Mini_service in
  let option value : form_option =
    { value; label = value; description = None }
  in
  let email =
    form_field ~key:"e" ~min_length:5 ~pattern:"^z"
      ~format:"email" ~options:[ option "zzzzz@example.com" ]
      F_string
  in
  check "form validate string order"
    (form_validate_value email (Some (Str "ab"))
     = Some "Must be at least 5 characters"
     && form_validate_value email (Some (Str "abcde"))
        = Some "Must match pattern: ^z"
     && form_validate_value email (Some (Str "zbcde"))
        = Some "Expected an email address"
     && form_validate_value email (Some (Str "z@b.co"))
        = Some "Select an available option"
     && form_validate_value email (Some (Str "zzzzz@example.com"))
        = None);
  let tags =
    form_field ~key:"tags" ~min_items:2 ~max_items:3
      ~options:[ option "a"; option "b"; option "c" ]
      F_multiselect
  in
  check "form validate multiselect order"
    (form_validate_value tags (Some (Str_list [ "x" ]))
     = Some "Select at least 2"
     && form_validate_value tags
          (Some (Str_list [ "a"; "b"; "c"; "x" ]))
        = Some "Select at most 3"
     && form_validate_value tags (Some (Str_list [ "a"; "x" ]))
        = Some "Select only available options");
  let count =
    form_field ~key:"n" ~minimum:10. ~maximum:20. F_integer
  in
  check "form validate integer before minimum"
    (form_validate_value count (Some (Num 5.5))
     = Some "Expected an integer"
     && form_validate_value count (Some (Num 5.))
        = Some "Must be at least 10"
     && form_validate_value count (Some (Num 25.))
        = Some "Must be at most 20")

(* --- mini review submit (footer.form.tsx submit +
       form.shared.ts formValidate): the error carries the
       field label, and an unacknowledged external field reads
       "Acknowledge <label>", not the session form's wording --- *)

let mini_state fields tab =
  let session = Session.create "ses_par573" in
  let state = Mini_live.create session in
  let view = Form_present.create_view ~title:"Ask" ~fields in
  { state with Mini_live.form_view = Some { view with tab } }

let mini_error state =
  match state.Mini_live.form_view with
  | Some view -> view.Form_present.error
  | None -> "<submitted>"

let () =
  let fields =
    [
      Form_present.make_field ~key:"name" ~title:"Name"
        ~required:true "string";
      Form_present.make_field ~key:"note" ~title:"Note" "string";
    ]
  in
  let state, _ =
    Mini_live.step_form_view (mini_state fields 2) Mini.Enter
  in
  check "mini review submit labels the error"
    (mini_error state = "Name: Answer required");
  let fields =
    [
      Form_present.make_field ~key:"ext" ~title:"Docs"
        ~url:"https://example.com" "external";
      Form_present.make_field ~key:"note" ~title:"Note" "string";
    ]
  in
  let state, _ =
    Mini_live.step_form_view (mini_state fields 2) Mini.Enter
  in
  check "mini review submit external wording"
    (mini_error state = "Acknowledge Docs")

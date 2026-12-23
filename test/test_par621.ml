(* par621: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/{context,footer,limit,mcp,todo}.tsx,
   routes/session/{sidebar,form}.tsx, component/{patch-diff,
   todo-item}.tsx, feature-plugins/system/diff-viewer{,-file-menu,
   -file-tree,-file-tree-utils,-image}.tsx, util/{diff,form,
   permission,session,todo,usage-limits}.ts, and
   mini/{catalog,form,permission,prompt,session,variant}.shared.ts,
   mini/{footer.form,footer.menu,footer.width,mono,splash,
   session-data,turn-summary,verbosity}.ts(x)).

   No provable gap found this pass beyond the divergences the
   earlier rescans already aligned to the cli-rs twins (empty
   form message/placeholder, Rust trim, mono glyphs); the probes
   below pin behaviour those rescans had not locked:
   - sidebar context gating (percent/cache/subagent rows ride
     on tokens/spent, cost alone still opens the section), MCP
     closed suffix at zero/one error, todo at two rows closed;
   - diff source list/labels, help groups/height, tree sort
     and duplicate/empty files, body anchors for reviewed and
     repeated visible files, heading counts;
   - mini permission run fallthroughs, escape vs cancel,
     reject message trimming, verbosity nearest-preset cycle,
     blocker precedence;
   - mini form placeholder/single/unsupported-pattern scope,
     duplicate-key answers, commit/pick/move no-ops;
   - session form/question single/confirm, when cascade with
     an external reference, multiselect extra rows, placeholder
     ranges, action/display/answered/reply, commit without
     validation for multiselect, update_custom no-resurrect. *)

open Ocaml_opencode_lib
module S = Mini_service
module F = Tui_feature
module P = Form_present

let check name cond = if not cond then failwith ("par621: " ^ name)

let contains haystack needle =
  let len = String.length haystack and nlen = String.length needle in
  let rec go i =
    i + nlen <= len && (String.sub haystack i nlen = needle || go (i + 1))
  in
  go 0

let sidebar_text sidebar =
  Tui_sidebar.render_sidebar ~color:false ~height:30 sidebar
  |> String.concat "\n"

let any_line sidebar needle = contains (sidebar_text sidebar) needle

(* --- sidebar: context gating, mcp suffix, todo at two --- *)

let () =
  (* context.tsx: Show when state() || cost() > 0; percent and
     cache rows live inside the state block, spent inside cost *)
  let cost_only =
    Tui_sidebar.create_sidebar ~cost:1.5 ~percent:50
      ~cached_percent:"80" ~color_enabled:false ()
  in
  check "context cost only opens section"
    (any_line cost_only "Context" && any_line cost_only "$1.50 spent");
  check "context percent/cache need tokens"
    (not (any_line cost_only "% used")
    && not (any_line cost_only "% cached"));
  let sub_only =
    Tui_sidebar.create_sidebar ~subagent_cost:2. ~color_enabled:false ()
  in
  check "context subagent alone hidden"
    (not (any_line sub_only "Context"));
  let tokens =
    Tui_sidebar.create_sidebar ~tokens:1234567 ~percent:0
      ~cached_percent:"0" ~cold_start:true ~color_enabled:false ()
  in
  check "context tokens grouped" (any_line tokens "1,234,567 tokens");
  check "context zero percent shown" (any_line tokens "0% used");
  check "context cold start row"
    (any_line tokens "cold start \u{00b7} 0% cached");
  (* mcp.tsx closed suffix: error clause only when bad > 0,
     singular at one *)
  let mcp status name = { Tui_sidebar.name; status } in
  let one_bad =
    Tui_sidebar.create_sidebar ~mcp_open:false ~color_enabled:false
      ~mcp:
        [
          mcp Tui_sidebar.Connected "a";
          mcp Tui_sidebar.Connected "b";
          mcp Tui_sidebar.Failed "c";
        ]
      ()
  in
  check "mcp closed one error singular"
    (any_line one_bad "MCP (2 active, 1 error)");
  check "mcp closed arrow" (any_line one_bad "\u{25b6} MCP");
  let no_bad =
    Tui_sidebar.create_sidebar ~mcp_open:false ~color_enabled:false
      ~mcp:
        [
          mcp Tui_sidebar.Connected "a";
          mcp Tui_sidebar.Disabled "b";
          mcp Tui_sidebar.Pending_mcp "c";
        ]
      ()
  in
  check "mcp closed zero errors omitted"
    (any_line no_bad "MCP (1 active)"
    && not (any_line no_bad "error"));
  let open_ =
    Tui_sidebar.create_sidebar ~mcp_open:true ~color_enabled:false
      ~mcp:
        [
          mcp Tui_sidebar.Pending_mcp "a";
          mcp Tui_sidebar.Disabled "b";
          mcp (Tui_sidebar.Other_mcp "warming") "c";
        ]
      ()
  in
  check "mcp open arrow" (any_line open_ "\u{25bc} MCP");
  check "mcp pending/disabled/other labels"
    (any_line open_ "Connecting" && any_line open_ "Disabled"
    && any_line open_ "warming");
  (* todo.tsx: at two rows the fold never engages, closed or
     not the rows show and no remaining suffix appears *)
  let todo content status = { Tui_sidebar.content; status } in
  let two_closed =
    Tui_sidebar.create_sidebar ~todo_open:false ~color_enabled:false
      ~todos:
        [
          todo "first task" Tui_sidebar.Pending;
          todo "second task" Tui_sidebar.Completed;
        ]
      ()
  in
  check "todo two closed rows still show"
    (any_line two_closed "first task"
    && any_line two_closed "second task");
  check "todo two closed no suffix"
    (not (any_line two_closed "remaining"));
  check "todo markers"
    (any_line two_closed "[ ] first task"
    && any_line two_closed "[\u{2713}] second task");
  let empty =
    Tui_sidebar.create_sidebar ~color_enabled:false ()
  in
  check "sidebar empty sections hidden"
    (not (any_line empty "Todo")
    && not (any_line empty "MCP")
    && not (any_line empty "Context")
    && not (any_line empty "Limit"))

(* --- diff: sources, help, tree, body anchors, heading --- *)

let diff_file ?(status = "modified") ?(additions = 1) ?(deletions = 1)
    ?(patch = "@@ -1 +1 @@\n-old\n+new\n") file : F.diff_file =
  { file; patch; additions; deletions; status }

let () =
  (* diff-viewer.tsx DIFF_SOURCES order and labels *)
  check "diff sources order"
    (F.diff_sources
    = [
        ("branch", "All", "Branch + local changes");
        ("committed", "Committed", "Branch commits only");
        ("working", "Uncommitted", "Local changes only");
        ("turn", "Last turn", "Latest session turn");
      ]);
  check "diff source labels"
    (List.map F.diff_source_label [ "branch"; "committed"; "working"; "turn" ]
    = [ "All"; "Committed"; "Uncommitted"; "Last turn" ]
    && F.diff_source_label "unknown" = "unknown");
  check "diff needs base"
    (F.diff_needs_base "branch" && F.diff_needs_base "committed"
    && not (F.diff_needs_base "working")
    && not (F.diff_needs_base "turn"));
  (* help dialog groups: tree/fullscreen rows only when those
     surfaces exist, reviewed label follows single *)
  let labels groups =
    List.concat_map
      (fun (title, rows) ->
        title :: List.map (fun (row : F.diff_help_row) -> row.help_label) rows)
      groups
  in
  let plain = labels (F.diff_help_groups ~single:false ~tree:false ~fullscreen:false) in
  check "help plain groups"
    (List.mem "Review" plain && List.mem "Scroll" plain
    && List.mem "View" plain
    && List.mem "Review + collapse / reopen" plain
    && not (List.mem "Show / hide file tree" plain)
    && not (List.mem "Full screen / split view" plain));
  let full = labels (F.diff_help_groups ~single:true ~tree:true ~fullscreen:true) in
  check "help full groups"
    (List.mem "Review + next / reopen" full
    && List.mem "Show / hide file tree" full
    && List.mem "Full screen / split view" full);
  (* height: content rows capped at terminal-6, floored at 1 *)
  let groups = F.diff_help_groups ~single:false ~tree:false ~fullscreen:false in
  check "help height cap"
    (F.diff_help_height ~terminal_height:10 groups = 4);
  check "help height floor"
    (F.diff_help_height ~terminal_height:3 groups = 1
    && F.diff_help_height ~terminal_height:100 [] = 1);
  check "help height content"
    (F.diff_help_height ~terminal_height:100 groups = 18);
  (* file tree: directories before files, JS string order
     (uppercase before lowercase), duplicates kept, a file with
     no segments skipped *)
  let tree =
    F.build_file_tree
      [
        diff_file "zebra.txt";
        diff_file "Apple.txt";
        diff_file "src/main.ml";
        diff_file "src/main.ml";
        diff_file "/";
        diff_file "";
      ]
  in
  let rows = F.flatten_file_tree tree in
  check "tree row names"
    (List.map (fun (row : F.tree_row) -> row.row_name) rows
    = [ "src"; "main.ml"; "main.ml"; "Apple.txt"; "zebra.txt" ]);
  check "tree ordered indexes skip directories"
    (F.ordered_patch_file_indexes rows = [ 2; 3; 1; 0 ]);
  check "tree patch indexes from files"
    (F.patch_file_indexes
       [ diff_file "b.txt"; diff_file "a/x.txt"; diff_file "a/y.txt" ]
    = [ 1; 2; 0 ]);
  (* body: a reviewed file collapses to its heading, an
     out-of-range visible index is skipped, a repeated visible
     file repeats and its hunk numbering continues per file *)
  let files =
    [
      diff_file "a.ml";
      diff_file ~patch:"@@ -1 +1 @@\n-x\n+y\n@@ -5 +5 @@\n-p\n+q\n" "b.ml";
    ]
  in
  let lines, file_anchors, hunk_anchors =
    F.diff_body_lines ~files ~visible:[ 0; 9; 1; 1 ] ~reviewed:[ "a.ml" ]
  in
  check "body reviewed collapses"
    (List.exists (fun line -> contains line "\u{2713}") lines
    && not (List.mem "-old" lines));
  check "body file anchors repeat"
    (List.map fst file_anchors = [ 0; 1; 1 ]);
  check "body hunk anchors renumber per file"
    (List.map (fun (f, h, _) -> (f, h)) hunk_anchors
    = [ (1, 0); (1, 1); (1, 2); (1, 3) ]);
  (* heading counts are the raw additions/deletions *)
  let heading =
    F.diff_heading_line ~width:40 ~compact:true ~reviewed:false
      (diff_file ~additions:12 ~deletions:3 "a.ml")
  in
  check "heading counts" (contains heading "+12 -3");
  check "heading exact width" (Tui.text_width heading = 40)

(* --- mini permission: fallthroughs, escape vs cancel --- *)

let () =
  let state : S.permission_state =
    {
      request_id = "r1";
      session_id = "s1";
      stage = S.Permission;
      selected = S.Once;
      message = "";
      submitting = false;
      can_always = true;
    }
  in
  let decision reply =
    match reply with
    | Some (reply : S.permission_reply) -> Some reply.decision
    | None -> None
  in
  (* permissionRun: in the permission stage only always/reject
     move stages; confirm/cancel/once all reply once *)
  check "permission confirm falls through to once"
    (decision (snd (S.permission_run state S.Confirm))
    = Some Permission.Once);
  check "permission cancel falls through to once"
    (decision (snd (S.permission_run state S.Cancel))
    = Some Permission.Once);
  (* in the always stage only cancel goes back; every other
     option replies always *)
  let always = { state with stage = S.Always; selected = S.Confirm } in
  check "always reject falls through to always"
    (decision (snd (S.permission_run always S.Reject_option))
    = Some Permission.Always);
  let back, reply = S.permission_run always S.Cancel in
  check "always cancel returns to permission"
    (back.stage = S.Permission && back.selected = S.Always_option
    && reply = None);
  (* reject stage never replies through run; submitting blocks *)
  let rejecting = { state with stage = S.Reject_stage } in
  check "reject stage run is inert"
    (snd (S.permission_run rejecting S.Once) = None
    && snd (S.permission_run rejecting S.Confirm) = None);
  check "submitting blocks run and reject"
    (snd (S.permission_run { state with submitting = true } S.Once)
     = None
    && S.permission_reject { state with submitting = true } = None);
  (* escape from always returns to always-option, from anywhere
     else lands on reject; cancel always lands permission/reject *)
  check "escape always"
    ((S.permission_escape always).stage = S.Permission
    && (S.permission_escape always).selected = S.Always_option);
  check "escape permission and reject"
    ((S.permission_escape state).stage = S.Reject_stage
    && (S.permission_escape rejecting).stage = S.Reject_stage);
  check "cancel from always differs from escape"
    ((S.permission_cancel always).stage = S.Permission
    && (S.permission_cancel always).selected = S.Reject_option);
  (* permissionReject trims the message, whitespace omits it,
     and no stage check applies *)
  let rejected =
    S.permission_reject { always with message = "  not now  " }
  in
  check "reject message trimmed"
    (match rejected with
     | Some reply ->
         reply.decision = Permission.Reject
         && reply.message = Some "not now"
         && reply.session_id = "s1" && reply.request_id = "r1"
     | None -> false);
  check "reject whitespace message omitted"
    (match S.permission_reject { state with message = "   " } with
     | Some reply -> reply.message = None
     | None -> false);
  (* options per stage, labels, always lines *)
  check "permission options"
    (S.permission_options S.Permission
     = [ S.Once; S.Always_option; S.Reject_option ]
    && S.permission_options S.Always = [ S.Confirm; S.Cancel ]
    && S.permission_options S.Reject_stage = []);
  check "permission labels"
    (List.map S.permission_label
       [ S.Once; S.Always_option; S.Reject_option; S.Confirm; S.Cancel ]
    = [ "Allow once"; "Always allow"; "Reject"; "Confirm"; "Cancel" ]);
  check "always lines star"
    (S.permission_always_lines ~action:"edit" ~save:[ "*" ]
    = [ "This will always allow edit for this project." ]);
  check "always lines patterns and empty"
    (S.permission_always_lines ~action:"edit" ~save:[ "src/*"; "*.ml" ]
     = [
         "This will always allow the following patterns for this project.";
         "- src/*";
         "- *.ml";
       ]
    && S.permission_always_lines ~action:"edit" ~save:[]
       = [
           "This will always allow the following patterns for this \
            project.";
         ]);
  (* session-data.ts: permission wins over form *)
  check "blocker precedence"
    (match
       S.pick_blocker_view ~permission:state
         ~form:(S.form_create { S.id = "f"; session_id = "s"; fields = [] })
         ()
     with
     | S.Permission_view _ -> true
     | _ -> false);
  check "blocker status words"
    (S.blocker_status (S.Permission_view state) = "awaiting permission"
    && S.blocker_status S.Prompt_view = "")

(* --- mini verbosity: nearest preset cycle --- *)

let () =
  let options knobs =
    let thinking, tools, shell, summary, footer = knobs in
    {
      Mini.default_options with
      Mini.thinking_show = thinking;
      tools_show = tools;
      shell_output_show = shell;
      turn_summary_show = summary;
      footer_show = footer;
    }
  in
  check "verbosity presets match"
    (S.match_verbosity (options (false, false, false, false, false))
     = S.Quiet
    && S.match_verbosity (options (true, false, false, true, true))
       = S.Default_verbosity
    && S.match_verbosity (options (true, true, true, true, true))
       = S.Everything
    && S.match_verbosity (options (true, true, false, false, false))
       = S.Custom_verbosity);
  check "verbosity labels"
    (List.map S.verbosity_label
       [ S.Quiet; S.Default_verbosity; S.Everything; S.Custom_verbosity ]
    = [ "Quiet"; "Default"; "Everything"; "Custom" ]);
  (* custom nearest quiet (distance 2 vs 3/3): forward lands
     default, backward stays quiet and is no change *)
  let custom = options (true, true, false, false, false) in
  check "verbosity custom cycle forward"
    (S.cycle_verbosity custom 1 = S.Default_verbosity
    && S.verbosity_change custom 1 = Some S.Default_verbosity);
  check "verbosity custom cycle backward clamps"
    (S.cycle_verbosity custom (-1) = S.Quiet);
  let quiet = options (false, false, false, false, false) in
  check "verbosity quiet backward is no change"
    (S.cycle_verbosity quiet (-1) = S.Quiet
    && S.verbosity_change quiet (-1) = None);
  let everything = options (true, true, true, true, true) in
  check "verbosity everything forward is no change"
    (S.cycle_verbosity everything 1 = S.Everything
    && S.verbosity_change everything 1 = None);
  (* applying a preset rewrites exactly the five knobs *)
  let applied = S.apply_verbosity custom S.Default_verbosity in
  check "verbosity apply preset"
    (S.verbosity_knobs applied = [ true; false; false; true; true ])

(* --- mini form: placeholder/single/unsupported/duplicates --- *)

let () =
  let field ?required ?options ?custom ?placeholder ?pattern ?default
      ?title ?url key type_ =
    S.form_field ?required ?options ?custom ?placeholder ?pattern
      ?default ?title ?url ~key type_
  in
  let option value : S.form_option =
    { value; label = value; description = None }
  in
  (* formPlaceholder: string keeps its own (even empty), every
     other type reads Enter a number *)
  check "mini placeholder string"
    (S.form_placeholder (Some (field "a" S.F_string)) = "Type your answer"
    && S.form_placeholder
         (Some (field ~placeholder:"" "a" S.F_string))
       = ""
    && S.form_placeholder
         (Some (field ~placeholder:"Name?" "a" S.F_string))
       = "Name?");
  check "mini placeholder other types"
    (List.for_all
       (fun type_ ->
         S.form_placeholder (Some (field "a" type_)) = "Enter a number")
       [ S.F_number; S.F_integer; S.F_boolean; S.F_multiselect; S.F_external ]
    && S.form_placeholder None = "Enter a number");
  (* formSingle: multiselect is the only non-single lone field *)
  let single type_ =
    S.form_single { S.id = "f"; session_id = "s"; fields = [ field "a" type_ ] }
  in
  check "mini single types"
    (single S.F_boolean && single S.F_number && single S.F_integer
    && single S.F_external && single S.F_string
    && not (single S.F_multiselect));
  check "mini single needs exactly one"
    (not
       (S.form_single
          {
            S.id = "f";
            session_id = "s";
            fields = [ field "a" S.F_boolean; field "b" S.F_boolean ];
          })
    && not (S.form_single { S.id = "f"; session_id = "s"; fields = [] }));
  (* formUnsupported: a pattern only blocks string fields *)
  check "mini unsupported pattern scope"
    (S.form_unsupported
       {
         S.id = "f";
         session_id = "s";
         fields = [ field ~pattern:"^a" "a" S.F_number ];
       }
     = None
    && S.form_unsupported
         {
           S.id = "f";
           session_id = "s";
           fields = [ field ~pattern:"^a" "a" S.F_string ];
         }
       = Some "Pattern-constrained forms are not supported in Mini yet.");
  check "mini unsupported empty"
    (S.form_unsupported { S.id = "f"; session_id = "s"; fields = [] }
    = Some "This form has no supported fields.");
  (* duplicate keys: initial answers take the last default at
     the first position; integer-like keys order numerically *)
  let dup_form : S.form =
    {
      id = "f";
      session_id = "s";
      fields =
        [
          field ~default:(S.Str "first") "10" S.F_string;
          field ~default:(S.Str "second") "2" S.F_string;
          field ~default:(S.Str "last") "10" S.F_string;
        ];
    }
  in
  check "mini duplicate key answers"
    ((S.form_create dup_form).answers
    = [ ("2", S.Str "second"); ("10", S.Str "last") ]);
  (* commit on boolean/external and pick out of range are
     no-ops that keep the error *)
  let bool_form : S.form =
    { id = "f"; session_id = "s"; fields = [ field "a" S.F_boolean ] }
  in
  let state = { (S.form_create bool_form) with error = "keep" } in
  check "mini commit boolean inert"
    ((S.form_commit_input state bool_form "yes").error = "keep");
  let ext_form : S.form =
    {
      id = "f";
      session_id = "s";
      fields = [ field ~url:"https://example.com" "a" S.F_external ];
    }
  in
  let state = { (S.form_create ext_form) with error = "keep" } in
  check "mini commit external inert"
    ((S.form_commit_input state ext_form "x").error = "keep");
  let pick_form : S.form =
    {
      id = "f";
      session_id = "s";
      fields =
        [
          field ~options:[ option "x"; option "y" ] "a" S.F_string;
          field "b" S.F_boolean;
        ];
    }
  in
  let state =
    { (S.form_create pick_form) with selected = 9; error = "keep" }
  in
  check "mini pick out of range inert"
    (let next = S.form_pick state pick_form in
     next.selected = 9 && next.error = "keep" && next.answers = []);
  (* move with no rows keeps state and error; set_field clamps *)
  let text_form : S.form =
    { id = "f"; session_id = "s"; fields = [ field "a" S.F_string ] }
  in
  let state = { (S.form_create text_form) with error = "keep" } in
  check "mini move no rows inert"
    ((S.form_move state text_form 1).error = "keep");
  check "mini set field clamps"
    ((S.form_set_field state text_form 99).field = 1
    && (S.form_set_field state text_form (-3)).field = 0);
  (* external validation labels by title, then url *)
  let validate fields answers =
    S.form_validate
      { S.id = "f"; session_id = "s"; fields }
      { (S.form_create { S.id = "f"; session_id = "s"; fields }) with answers }
  in
  check "mini external acknowledge label"
    (validate
       [ field ~title:"Terms" ~url:"https://example.com" "a" S.F_external ]
       []
     = Some "Acknowledge Terms"
    && validate
         [ field ~url:"https://example.com" "a" S.F_external ]
         []
       = Some "Acknowledge https://example.com"
    && validate
         [ field ~url:"https://example.com" "a" S.F_external ]
         [ ("a", S.Bool true) ]
       = None)

(* --- session form/question --- *)

let () =
  let field ?title ?required ?custom ?default ?options ?has_options
      ?format ?placeholder ?minimum ?maximum ?when_ ?url key type_ =
    P.make_field ?title ?required ?custom ?default ?options ?has_options
      ?format ?placeholder ?minimum ?maximum ?when_ ?url ~key type_
  in
  let view fields = P.create_view ~title:"Q" ~fields in
  (* single: only a lone boolean or string-with-options *)
  check "session single types"
    (P.single (view [ field "a" "boolean" ])
    && P.single
         (view
            [
              field ~options:[ ("x", "X", None) ] "a" "string";
            ])
    && P.single (view [ field ~options:[] ~has_options:true "a" "string" ])
    && not (P.single (view [ field "a" "string" ]))
    && not (P.single (view [ field "a" "number" ]))
    && not (P.single (view [ field "a" "multiselect" ]))
    && not (P.single (view [ field ~url:"https://e" "a" "external" ]))
    && not (P.single (view [])));
  check "session confirm empty and past end"
    (P.confirm (view [])
    && P.confirm { (view [ field "a" "boolean"; field "b" "boolean" ]) with tab = 2 }
    && not (P.confirm (view [ field "a" "boolean" ])));
  (* when: an external field never feeds the answers map, an
     inactive field cascades, neq on unanswered is false *)
  let cond key op value : P.when_condition =
    { when_key = key; when_op = op; when_value = value }
  in
  let gated =
    view
      [
        field ~url:"https://e" "ext" "external";
        field ~when_:[ cond "ext" "eq" (Json.Bool true) ] "a" "string";
        field ~when_:[ cond "a" "neq" (Json.String "x") ] "b" "string";
        field "c" "string";
      ]
  in
  let gated =
    { gated with answers = [ ("ext", Json.Bool true) ] }
  in
  check "session when external does not feed"
    (List.map (fun (f : P.field) -> f.key) (P.active_fields gated)
    = [ "ext"; "c" ]);
  let chain =
    view
      [
        field "a" "string";
        field ~when_:[ cond "a" "eq" (Json.String "yes") ] "b" "string";
        field ~when_:[ cond "b" "eq" (Json.String "yes") ] "c" "string";
      ]
  in
  check "session when cascade unanswered"
    (List.map (fun (f : P.field) -> f.key) (P.active_fields chain)
    = [ "a" ]);
  let chain =
    {
      chain with
      answers = [ ("a", Json.String "yes"); ("b", Json.String "yes") ];
    }
  in
  check "session when cascade answered"
    (List.map (fun (f : P.field) -> f.key) (P.active_fields chain)
    = [ "a"; "b"; "c" ]);
  (* multiselect rows: unknown answer values grow extra rows,
     duplicates included, the custom-held value excluded *)
  let multi =
    field ~custom:true
      ~options:[ ("x", "X", None); ("y", "Y", None) ]
      "m" "multiselect"
  in
  let multi_view =
    {
      (view [ multi ]) with
      answers =
        [
          ( "m",
            Json.Array
              [
                Json.String "x";
                Json.String "custom1";
                Json.String "custom1";
                Json.String "other";
              ] );
        ];
      custom = [ ("m", "other") ];
    }
  in
  check "session multi extra rows"
    (List.map (fun (_, label, _) -> label) (P.rows_of multi_view multi)
    = [ "X"; "Y"; "custom1"; "custom1" ]);
  (* placeholder: format defaults and number ranges *)
  check "session placeholder formats"
    (P.placeholder (field ~format:"email" "a" "string")
     = "name@example.com"
    && P.placeholder (field ~format:"uri" "a" "string")
       = "https://example.com"
    && P.placeholder (field ~format:"date" "a" "string") = "YYYY-MM-DD"
    && P.placeholder (field ~format:"date-time" "a" "string")
       = "YYYY-MM-DDTHH:MM:SSZ"
    && P.placeholder (field "a" "string") = "Type your answer");
  check "session placeholder number ranges"
    (P.placeholder (field ~minimum:2. ~maximum:5. "a" "number") = "2-5"
    && P.placeholder (field ~minimum:2. "a" "integer") = "at least 2"
    && P.placeholder (field ~maximum:5. "a" "number") = "at most 5"
    && P.placeholder (field "a" "number") = "Type your answer");
  (* action label by stage *)
  let multi_view2 = view [ multi; field "b" "boolean" ] in
  check "session action multi toggle/edit/done"
    (P.action_label multi_view2 = "toggle"
    && P.action_label
         { multi_view2 with selected = 2 }
       = "edit"
    && P.action_label
         { multi_view2 with selected = 2; editing = true }
       = "done");
  check "session action confirm and single"
    (P.action_label { multi_view2 with tab = 2 } = "submit"
    && P.action_label (view [ field "a" "boolean" ]) = "submit"
    && P.action_label (view [ field "a" "string"; field "b" "string" ])
       = "confirm");
  (* display / answered / reply over active fields *)
  let review =
    view
      [
        field ~title:"Name" "name" "string";
        field ~required:true "age" "integer";
        field ~url:"https://e" "ext" "external";
      ]
  in
  check "session display unanswered and required"
    (P.display_value review (List.nth review.view_fields 0)
     = "(not answered)"
    && P.display_value review (List.nth review.view_fields 1)
       = "Answer required"
    && P.display_value review (List.nth review.view_fields 2)
       = "(acknowledgement required)");
  let review =
    {
      review with
      answers =
        [
          ("name", Json.String "Ada");
          ("age", Json.Number "36");
          ("ext", Json.Bool true);
        ];
    }
  in
  check "session display answered"
    (P.display_value review (List.nth review.view_fields 0) = "Ada"
    && P.display_value review (List.nth review.view_fields 2)
       = "Acknowledged"
    && P.answered_count review = 3);
  check "session reply active answers"
    (P.reply_answers review
    = [
        ("name", Json.String "Ada");
        ("age", Json.Number "36");
        ("ext", Json.Bool true);
      ]);
  check "session validate external first"
    (P.validate (view [ field ~required:true "a" "string";
                         field ~title:"Terms" ~url:"https://e" "ext" "external" ])
    = Some "External action must be acknowledged: Terms");
  (* commitInput on multiselect never validates: a required
     empty custom commit still succeeds and stores [] *)
  let required_multi =
    field ~required:true ~custom:true
      ~options:[ ("x", "X", None) ] "m" "multiselect"
  in
  let commit_view =
    {
      (view [ required_multi; field "b" "boolean" ]) with
      selected = 1;
      editing = true;
      text = "";
    }
  in
  let committed, ok = P.commit_input commit_view in
  check "session commit required multi empty succeeds"
    (ok && P.answer_of committed "m" = Some (Json.Array []));
  (* update_custom re-reporting the stored text does not
     resurrect a removed answer *)
  let custom_field =
    field ~custom:true ~options:[ ("x", "X", None) ] "a" "string"
  in
  let custom_view =
    {
      (view [ custom_field; field "b" "boolean" ]) with
      custom = [ ("a", "typed") ];
      answers = [];
    }
  in
  let updated = P.update_custom custom_view custom_field "typed" in
  check "session update custom same text no resurrect"
    (P.answer_of updated "a" = None);
  let updated = P.update_custom custom_view custom_field "other" in
  check "session update custom new text answers"
    (P.answer_of updated "a" = Some (Json.String "other"))

let () = print_endline "par621 ok"

(* par617: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/{context,footer,limit,mcp,todo}.tsx,
   routes/session/{sidebar,form}.tsx, component/patch-diff.tsx,
   feature-plugins/system/diff-viewer{,-file-menu,-file-tree,
   -file-tree-utils,-image}.tsx, util/{diff,form,session,todo,
   connected-provider,usage-limits}.ts, ui/layout.ts, and
   mini/{catalog,form,prompt,session,variant}.shared.ts,
   mini/{footer.form,footer.width,mono,splash,session-data,
   turn-summary}.ts(x), plus the cli-rs twins the earlier
   rescans aligned to where TS and cli-rs diverge).

   No provable gap found this pass; the probes below pin
   behaviour the earlier rescans had not locked:
   - sidebar MCP error count (failed + needs_auth, pluralised)
     and todo remaining (pending + in_progress only), and the
     Limit section's formatDollars sliver/whole readings;
   - diff image height clamp (max 3, min 8, floor(height/4)),
     the ready/loading body slot shape, isDiffImageFile edges,
     the compact/tree-width layout boundaries, directory-chain
     truncation with an empty segment, and tree row status for
     directory/out-of-range/unknown rows;
   - mini entry splash trailing-slash and mono-ellipsis path
     stages, an empty statusline context group still spending
     its separator (unlike empty cost/provider), duplicate
     provider/model rows in formatModelLabel, and the mono
     snapshot cell map;
   - mini form validation order at the required-empty gate
     (it fires before the type check, so a required
     multiselect holding "" reads as the select wording),
     optional-empty email, UTF-16 minLength, multiselect
     custom replacement duplicates, and a hex number commit. *)

open Ocaml_opencode_lib
module S = Mini_service
module F = Tui_feature

let check name cond = if not cond then failwith ("par617: " ^ name)

let contains haystack needle =
  let len = String.length haystack and nlen = String.length needle in
  let rec go i =
    i + nlen <= len && (String.sub haystack i nlen = needle || go (i + 1))
  in
  go 0

let any_line sidebar needle =
  Tui_sidebar.render_sidebar ~color:false ~height:30 sidebar
  |> List.exists (fun line -> contains line needle)

(* --- sidebar: MCP bad count, todo remaining, limit dollars --- *)

let () =
  let mcp =
    [
      { Tui_sidebar.name = "alpha"; status = Tui_sidebar.Connected };
      { Tui_sidebar.name = "beta"; status = Tui_sidebar.Needs_auth };
      { Tui_sidebar.name = "gamma"; status = Tui_sidebar.Failed };
    ]
  in
  let closed =
    Tui_sidebar.create_sidebar ~mcp ~mcp_open:false ~color_enabled:false ()
  in
  (* mcp.tsx: bad counts failed + needs_auth; the suffix
     pluralises only past one *)
  check "mcp closed suffix counts needs_auth as error"
    (any_line closed "MCP (1 active, 2 errors)");
  let open_ =
    Tui_sidebar.create_sidebar ~mcp ~mcp_open:true ~color_enabled:false ()
  in
  check "mcp needs_auth label" (any_line open_ "Sign in");
  check "mcp failed label" (any_line open_ "Error");
  let todos =
    [
      { Tui_sidebar.content = "one"; status = Tui_sidebar.Pending };
      { Tui_sidebar.content = "two"; status = Tui_sidebar.In_progress };
      { Tui_sidebar.content = "three"; status = Tui_sidebar.Cancelled };
      { Tui_sidebar.content = "four"; status = Tui_sidebar.Completed };
    ]
  in
  let todo_closed =
    Tui_sidebar.create_sidebar ~todos ~todo_open:false ~color_enabled:false
      ()
  in
  (* todo.tsx remaining: pending + in_progress only *)
  check "todo remaining excludes cancelled/completed"
    (any_line todo_closed "Todo (2 remaining)");
  (* limit.tsx: formatDollars(left) ^ " remaining"; a positive
     sliver is <$0.01, a whole amount drops the cents *)
  let sliver =
    Tui_sidebar.create_sidebar ~limit_left:0.005 ~color_enabled:false ()
  in
  check "limit sliver" (any_line sliver "<$0.01 remaining");
  let whole =
    Tui_sidebar.create_sidebar ~limit_left:5. ~color_enabled:false ()
  in
  check "limit whole dollars" (any_line whole "$5 remaining");
  check "limit header" (any_line whole "Limit")

(* --- diff image: height clamp, body slot, extension gate --- *)

let diff_file file status : F.diff_file =
  { file; patch = ""; additions = 0; deletions = 0; status }

let () =
  (* diff-viewer-image.tsx height: max(3, min(8, floor(h / 4))) *)
  check "image height floor"
    (F.diff_image_height ~terminal_height:0 = 3
    && F.diff_image_height ~terminal_height:11 = 3
    && F.diff_image_height ~terminal_height:12 = 3
    && F.diff_image_height ~terminal_height:15 = 3);
  check "image height steps"
    (F.diff_image_height ~terminal_height:16 = 4
    && F.diff_image_height ~terminal_height:31 = 7
    && F.diff_image_height ~terminal_height:32 = 8
    && F.diff_image_height ~terminal_height:200 = 8);
  (* the ready slot is height picture rows, a gap, then the
     size/enlarge row, inside label + gap + trailing blank *)
  check "image ready body"
    (F.diff_image_body_lines ~terminal_height:12
       (Some (F.Diff_preview_ready (800, 600)))
    = [
        "Working tree preview";
        "";
        "";
        "";
        "";
        "";
        "800 x 600  Click to enlarge";
        "";
      ]);
  check "image loading body keeps slot height"
    (F.diff_image_body_lines ~terminal_height:12 None
    = [ "Working tree preview"; ""; "Loading image…"; ""; ""; ""; ""; "" ]);
  (* isDiffImageFile /\.(png|jpe?g|webp|gif)$/i *)
  check "image extension gate"
    (F.is_diff_image_file ".png"
    && F.is_diff_image_file "a.JPG"
    && F.is_diff_image_file "a.jpeg"
    && F.is_diff_image_file "a.webp"
    && not (F.is_diff_image_file "a.jpegg")
    && not (F.is_diff_image_file "a.png ")
    && not (F.is_diff_image_file "png")
    && not (F.is_diff_image_file "a.svg"));
  (* previewed: any non-committed mode, unless deleted *)
  check "image previewed modes"
    (F.diff_previewed ~mode:"working" (diff_file "a.png" "added")
    && F.diff_previewed ~mode:"branch" (diff_file "a.png" "modified")
    && F.diff_previewed ~mode:"turn" (diff_file "a.png" "modified")
    && not (F.diff_previewed ~mode:"committed" (diff_file "a.png" "modified"))
    && not (F.diff_previewed ~mode:"working" (diff_file "a.png" "deleted")))

(* --- diff layout boundaries, chain truncation, row status --- *)

let () =
  (* FULL_LAYOUT_MIN_WIDTH = 30 + 2*2 + floor(108/2) = 88 *)
  check "diff compact boundary"
    (F.diff_compact 87 && not (F.diff_compact 88));
  (* fileTreeWidth: clamp(floor(width/4), 30, 40) *)
  check "diff tree width clamp"
    (F.diff_file_tree_width 119 = 30
    && F.diff_file_tree_width 120 = 30
    && F.diff_file_tree_width 124 = 31
    && F.diff_file_tree_width 159 = 39
    && F.diff_file_tree_width 160 = 40
    && F.diff_file_tree_width 1000 = 40);
  check "diff patch pane subtracts tree and insets"
    (F.diff_patch_pane_width ~width:160 ~tree:true = 116
    && F.diff_patch_pane_width ~width:160 ~tree:false = 156
    && F.diff_patch_pane_width ~width:88 ~tree:true = 54);
  check "diff split needs 100 of pane"
    (F.diff_split_available ~width:160 ~tree:true
    && not (F.diff_split_available ~width:88 ~tree:true));
  (* truncateDirectoryChain drops whole leading segments; an
     empty segment is a segment and is kept *)
  check "chain truncation 5" (F.truncate_directory_chain "a/b/c/d" 5 = "…/c/d");
  check "chain truncation 4" (F.truncate_directory_chain "a/b/c/d" 4 = "…/d");
  check "chain truncation exact" (F.truncate_directory_chain "aa/bb" 5 = "aa/bb");
  check "chain truncation empty segment"
    (F.truncate_directory_chain "aa//c" 4 = "…//c");
  let row index kind : F.tree_row =
    {
      row_id = 0;
      row_depth = 0;
      row_kind = kind;
      row_name = "x";
      row_file_index = index;
    }
  in
  let files = [ diff_file "a.txt" "modified"; diff_file "b.txt" "renamed" ] in
  (* fileTreeRowStatus: directory and out-of-range rows show
     nothing, even reviewed; an unknown status reads ? *)
  check "tree row status edges"
    (F.tree_row_status files (row None `Directory) ~reviewed:true = ""
    && F.tree_row_status files (row (Some 9) `File) ~reviewed:true = ""
    && F.tree_row_status files (row (Some 0) `File) ~reviewed:false = "M"
    && F.tree_row_status files (row (Some 0) `File) ~reviewed:true = "✓"
    && F.tree_row_status files (row (Some 1) `File) ~reviewed:false = "?")

(* --- mini splash, statusline, model label, mono snapshot --- *)

let () =
  (* splash.ts entrySplashLayout: a trailing slash leaves the
     leaf stage, then the full detail stage replaces it *)
  check "splash trailing slash detail wins when it fits"
    (Mini.entry_splash_layout ~width:40 ~version:"" ~detail:"a/" ~mono:false
    = ("▪ oc mini", " · a/"));
  check "splash slash-only detail"
    (Mini.entry_splash_layout ~width:40 ~version:"" ~detail:"/" ~mono:false
    = ("▪ oc mini", " · /"));
  (* mono paths carry a three-cell ellipsis, so ".../cd" is
     not narrower than "ab/cd" and no path stage is offered:
     at width 18 the leaf stands, the detail cannot *)
  check "splash mono ellipsis path filtered"
    (Mini.entry_splash_layout ~width:18 ~version:"" ~detail:"ab/cd"
       ~mono:true
    = ("[O] oc mini", " - cd"));
  check "splash mono detail at full width"
    (Mini.entry_splash_layout ~width:19 ~version:"" ~detail:"ab/cd"
       ~mono:true
    = ("[O] oc mini", " - ab/cd"));
  (* footer.width.ts: the context stage is admitted on the
     object's presence, so an empty compact/full still spends
     its separator, unlike the truthiness-checked cost *)
  let groups =
    Mini.footer_statusline_policy ~width:40 ~mono:false
      ~model:("m", None) ~context:("", "") ~cost:"$1" ()
  in
  check "statusline empty context spends separator"
    (Mini.statusline_text ~mono:false groups = "m ·  · $1");
  (* variant.shared.ts formatModelLabel: provider/model lookup
     is find-first, and empty names are kept (?? fallback) *)
  let model id name : S.catalog_model =
    { id; name; cost_input = None; status = "active"; variants = [] }
  in
  let providers : S.catalog_provider list =
    [
      { id = "p"; name = "First"; models = [ model "m" "One"; model "m" "Two" ] };
      { id = "p"; name = "Second"; models = [ model "m" "Three" ] };
      { id = "empty"; name = ""; models = [ model "m" "" ] };
    ]
  in
  let ref provider_id : Model_ref.t =
    { provider_id; model_id = "m"; variant = None }
  in
  check "model label duplicate provider/model first wins"
    (S.format_model_label ~providers (ref "p") (Some "high")
    = "One · First · high");
  check "model label empty names kept"
    (S.format_model_label ~providers (ref "empty") None = " · ");
  check "model label unknown ids fall back"
    (S.format_model_label ~providers (ref "nope") None = "m · nope");
  (* mono.ts monoSnapshot/monoCell: box drawing maps to - and
     |, other glyphs to their first ASCII cell, a wide glyph
     keeps its second cell blank *)
  check "mono snapshot cells"
    (Mini.mono_snapshot_text "a─b│c…" = "a-b|c."
    && Mini.mono_snapshot_text "你x" = "? x"
    && Mini.mono_snapshot_text "→a" = "-a")

(* --- mini form: validation order and custom replacement --- *)

let () =
  let field ?required ?format ?min_length key type_ =
    S.form_field ?required ?format ?min_length ~key type_
  in
  (* util/form.ts formValidateValue: the required-empty gate
     runs before the type check *)
  check "required multiselect empty string wording"
    (S.form_validate_value
       (field ~required:true "a" S.F_multiselect)
       (Some (S.Str ""))
    = Some "Select at least one option");
  check "required number empty string wording"
    (S.form_validate_value (field ~required:true "a" S.F_number)
       (Some (S.Str ""))
    = Some "Answer required");
  (* an optional field holding "" is still format-checked *)
  check "optional empty email still invalid"
    (S.form_validate_value
       (field ~format:"email" "a" S.F_string)
       (Some (S.Str ""))
    = Some "Expected an email address");
  (* minLength counts UTF-16 code units: one astral char is 2 *)
  check "minLength utf16 units"
    (S.form_validate_value
       (field ~min_length:3 "a" S.F_string)
       (Some (S.Str "\u{1f600}"))
    = Some "Must be at least 3 characters"
    && S.form_validate_value
         (field ~min_length:3 "a" S.F_string)
         (Some (S.Str "\u{1f600}a"))
       = None);
  (* formSetMultiselectCustom: an empty previous removes
     nothing (the "" answer row survives), replacing a custom
     value removes its first occurrence only, and re-adding a
     value already present does not duplicate it *)
  check "multiselect custom empty previous keeps empty row"
    (S.set_multiselect_custom (Some (S.Str_list [ "" ])) (Some "") "x"
    = [ ""; "x" ]);
  check "multiselect custom replace duplicate"
    (S.set_multiselect_custom
       (Some (S.Str_list [ "x"; "x" ]))
       (Some "x") "x"
    = [ "x" ]);
  check "multiselect custom clear"
    (S.set_multiselect_custom
       (Some (S.Str_list [ "a"; "x" ]))
       (Some "x") ""
    = [ "a" ]);
  check "multiselect toggle duplicate removes one"
    (S.toggle_multiselect (Some (S.Str_list [ "x"; "x" ])) "x" = [ "x" ]);
  (* formCommitInput on a number field: a hex literal is not a
     number the commit accepts, and the answer stays unset *)
  let form : S.form =
    { id = "f"; session_id = "s"; fields = [ field "n" S.F_number ] }
  in
  let state = S.form_commit_input (S.form_create form) form "0x10" in
  check "number commit hex rejected"
    (state.error = "Expected a number" && state.answers = []);
  let state = S.form_commit_input (S.form_create form) form " +3 " in
  check "number commit signed"
    (state.error = "" && state.answers = [ ("n", S.Num 3.) ])

let () = print_endline "par617 ok"

(* par625: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/{context,footer,limit,mcp,todo}.tsx,
   routes/session/{sidebar,form}.tsx, component/{patch-diff,
   todo-item}.tsx, feature-plugins/system/diff-viewer{,-file-menu,
   -file-tree,-file-tree-utils,-image}.tsx, util/{diff,form,
   permission,session,todo,connected-provider,usage-limits}.ts,
   ui/layout.ts, and mini/{catalog,form,permission,prompt,session,
   variant}.shared.ts, mini/{footer.form,footer.width,mono,splash,
   session-data,turn-summary,verbosity}.ts(x), plus the cli-rs
   twins the earlier rescans aligned to where TS and cli-rs
   diverge).

   No provable gap found this pass beyond the divergences the
   earlier rescans already aligned to the cli-rs twins; the probes
   below pin behaviour those rescans had not locked:
   - sidebar disabled builtin sections (a deactivated plugin's
     slot never mounts: context/limit/mcp/todo/footer each drop
     out alone), sidebar_shown open/config/wide/child matrix, and
     the scroll clamp at both ends;
   - diff tree segment filtering (empty segments, trailing slash,
     duplicate files), directory-before-file and case-sensitive
     sort, toggle_directory inert on file/unknown rows, heading
     zero counts, split_added_patch marker-only zero-count chunk
     list, and split_patch_hunks single/no-hunk passthrough;
   - mini statusline identity truncation boundary (name exactly
     cells + ellipsis wide stays whole, one wider truncates, the
     variant rides outside the cell budget), an empty status text
     still admitting its expanded stage, and splash title
     whitespace collapse/fallback;
   - mini form duplicate-key custom stale entry, form_answer
     keeping false/zero/empty-string/external-true while omitting
     undefined, commit not advancing the field, pick/acknowledge
     advancing only outside single forms;
   - session form answered_count over duplicate keys with
     different constraints, reply over inactive fields, focus_tab
     wraparound and single-field pinning, and commit of a
     configured option clearing the custom text. *)

open Ocaml_opencode_lib
module S = Mini_service
module F = Tui_feature
module P = Form_present

let check name cond = if not cond then failwith ("par625: " ^ name)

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

(* --- sidebar: disabled sections, shown matrix, scroll clamp --- *)

let () =
  let full =
    Tui_sidebar.create_sidebar ~tokens:100 ~limit_left:5.
      ~mcp:[ { Tui_sidebar.name = "alpha"; status = Tui_sidebar.Connected } ]
      ~todos:[ { Tui_sidebar.content = "one"; status = Tui_sidebar.Pending } ]
      ~onboarding:true ~directory:"~/proj" ~color_enabled:false ()
  in
  check "sidebar all sections present"
    (any_line full "Context" && any_line full "Limit"
    && any_line full "MCP" && any_line full "Todo"
    && any_line full "Getting started" && any_line full "~/proj");
  let without id = { full with Tui_sidebar.disabled_sections = [ id ] } in
  check "sidebar context disabled alone"
    (not (any_line (without "opencode.sidebar.context") "Context")
    && any_line (without "opencode.sidebar.context") "Limit");
  check "sidebar limit disabled alone"
    (not (any_line (without "opencode.sidebar.limit") "Limit")
    && any_line (without "opencode.sidebar.limit") "Context");
  check "sidebar mcp disabled alone"
    (not (any_line (without "opencode.sidebar.mcp") "alpha")
    && any_line (without "opencode.sidebar.mcp") "Todo");
  check "sidebar todo disabled alone"
    (not (any_line (without "opencode.sidebar.todo") "[ ] one")
    && any_line (without "opencode.sidebar.todo") "alpha");
  check "sidebar footer disabled drops card and directory"
    (not (any_line (without "opencode.sidebar.footer") "Getting started")
    && not (any_line (without "opencode.sidebar.footer") "~/proj")
    && any_line (without "opencode.sidebar.footer") "Context");
  (* sidebar_shown: explicit open always shows (narrow overlay),
     auto shows only wide and unhidden, child does not gate *)
  let shown ~open_ ~config_hide ~wide ~is_child =
    Tui_sidebar.sidebar_shown ~is_child ~config_hide ~wide
      (Tui_sidebar.create_sidebar ~open_ ~color_enabled:false ())
  in
  check "sidebar shown open narrow hidden-config"
    (shown ~open_:true ~config_hide:true ~wide:false ~is_child:false);
  check "sidebar shown auto wide"
    (shown ~open_:false ~config_hide:false ~wide:true ~is_child:false);
  check "sidebar shown auto narrow hidden"
    (not (shown ~open_:false ~config_hide:false ~wide:false ~is_child:false));
  check "sidebar shown config hide wide hidden"
    (not (shown ~open_:false ~config_hide:true ~wide:true ~is_child:false));
  check "sidebar shown child same as root"
    (shown ~open_:false ~config_hide:false ~wide:true ~is_child:true
    && not (shown ~open_:false ~config_hide:true ~wide:true ~is_child:true));
  (* scroll clamp: negative and past-end offsets pin to the range *)
  let tall =
    Tui_sidebar.create_sidebar
      ~todos:
        (List.init 20 (fun i ->
             {
               Tui_sidebar.content = Printf.sprintf "todo %d" i;
               status = Tui_sidebar.Pending;
             }))
      ~color_enabled:false ()
  in
  check "sidebar scroll clamp negative"
    (Tui_sidebar.clamp_sidebar_scroll ~body_height:5
       { tall with Tui_sidebar.scroll = -3 }
     = 0);
  let clamped =
    Tui_sidebar.clamp_sidebar_scroll ~body_height:5
      { tall with Tui_sidebar.scroll = 1000 }
  in
  check "sidebar scroll clamp past end"
    (clamped > 0
    && Tui_sidebar.clamp_sidebar_scroll ~body_height:5
         { tall with Tui_sidebar.scroll = clamped }
       = clamped);
  check "sidebar scroll clamp body covers content"
    (Tui_sidebar.clamp_sidebar_scroll ~body_height:100
       { tall with Tui_sidebar.scroll = 7 }
     = 0)

(* --- diff: tree segments/sort/toggle, heading, patch splits --- *)

let diff_file ?(status = "modified") ?(additions = 1) ?(deletions = 1)
    ?(patch = "@@ -1 +1 @@\n-old\n+new\n") file : F.diff_file =
  { file; patch; additions; deletions; status }

let () =
  let names rows = List.map (fun (row : F.tree_row) -> row.row_name) rows in
  (* buildFileTree: split("/").filter(Boolean) drops empty
     segments, so "//a//b.txt/" is the a/b.txt file *)
  let tree = F.build_file_tree [ diff_file "//a//b.txt/" ] in
  check "tree empty segments filtered"
    (names (F.flatten_file_tree tree) = [ "a"; "b.txt" ]);
  (* a path of only slashes has no segments and no node, but the
     following file keeps its original fileIndex *)
  let tree = F.build_file_tree [ diff_file "///"; diff_file "x.txt" ] in
  check "tree slash-only file skipped"
    (names (F.flatten_file_tree tree) = [ "x.txt" ]
    && F.patch_file_indexes [ diff_file "///"; diff_file "x.txt" ] = [ 1 ]);
  (* duplicate files stay two rows with their own indexes *)
  let tree =
    F.build_file_tree [ diff_file "a.txt"; diff_file "a.txt" ]
  in
  check "tree duplicate files kept"
    (F.ordered_patch_file_indexes (F.flatten_file_tree tree) = [ 0; 1 ]);
  (* compareFileTreeNodes: directories before files, then JS
     string order (uppercase before lowercase) *)
  let tree =
    F.build_file_tree
      [
        diff_file "b.txt";
        diff_file "Zdir/inner.txt";
        diff_file "a.txt";
        diff_file "adir/inner.txt";
      ]
  in
  check "tree sort directories then case"
    (names (F.flatten_file_tree ~expanded:[] tree)
    = [ "Zdir"; "adir"; "a.txt"; "b.txt" ]);
  (* toggleFileTreeDirectory: only a directory row toggles *)
  let tree = F.build_file_tree [ diff_file "dir/a.txt"; diff_file "b.txt" ] in
  let rows = F.flatten_file_tree tree in
  let dir_id = (List.hd rows).row_id in
  let file_id =
    (List.find (fun (row : F.tree_row) -> row.row_name = "b.txt") rows).row_id
  in
  check "tree toggle directory"
    (F.toggle_directory tree [] (Some dir_id) = [ dir_id ]
    && F.toggle_directory tree [ dir_id ] (Some dir_id) = []);
  check "tree toggle file and unknown inert"
    (F.toggle_directory tree [ dir_id ] (Some file_id) = [ dir_id ]
    && F.toggle_directory tree [ dir_id ] (Some 999) = [ dir_id ]
    && F.toggle_directory tree [ dir_id ] None = [ dir_id ]);
  (* heading counts render even at zero on both sides *)
  let heading =
    F.diff_heading_line ~width:40 ~compact:true ~reviewed:false
      (diff_file ~additions:0 ~deletions:0 "a.txt")
  in
  check "heading zero counts"
    (contains heading "+0 -0" && Tui.text_width heading = 40);
  (* splitAddedPatch: a marker-only zero-count patch splits to
     no chunks; the marker rides only the last chunk otherwise *)
  check "split added marker only zero"
    (Tui_util.split_added_patch
       "@@ -0,0 +1,0 @@\n\\ No newline at end of file" 10
     = Some []);
  (match
     Tui_util.split_added_patch
       "@@ -0,0 +1,3 @@\n+a\n+b\n+c\n\\ No newline at end of file" 2
   with
  | Some [ first; second ] ->
      check "split added marker last chunk only"
        (not (contains first.patch "No newline")
        && contains second.patch "\\ No newline at end of file"
        && first.rows = 2 && second.rows = 1)
  | _ -> check "split added marker shape" false);
  (* splitPatchHunks: zero or one hunk passes through whole,
     with no header and no row count *)
  let single = Tui_util.split_patch_hunks "@@ -1 +1 @@\n-a\n+b\n" in
  check "split hunks single passthrough"
    (match single with
    | [ hunk ] ->
        hunk.hunk_header = None && hunk.hunk_rows = None
        && hunk.hunk_patch = "@@ -1 +1 @@\n-a\n+b\n"
    | _ -> false);
  let none = Tui_util.split_patch_hunks "plain text\n" in
  check "split hunks no hunk passthrough"
    (match none with
    | [ hunk ] -> hunk.hunk_patch = "plain text\n" && hunk.hunk_header = None
    | _ -> false)

(* --- mini: statusline identity, expanded status, splash title --- *)

let () =
  let policy ~width ?status ?model ?work () =
    Mini.footer_statusline_policy ~width ~mono:false ?status ?model ?work ()
    |> Mini.statusline_text ~mono:false
  in
  (* identity(8): a name exactly 8 + ellipsis wide stays whole;
     one cell wider truncates to 8 + ellipsis. The width pins
     the identity(8) stage (identity(24) would restore the whole
     name at a wider width). The variant is appended after
     truncation, outside the cell budget *)
  check "statusline identity exact boundary"
    (policy ~width:9 ~model:("123456789", None) () = "123456789");
  check "statusline identity one over truncates"
    (policy ~width:9 ~model:("1234567890", None) () = "12345678\u{2026}");
  check "statusline identity variant outside budget"
    (policy ~width:16 ~model:("1234567890", Some "high") ()
     = "12345678\u{2026} [high]");
  check "statusline identity empty variant no brackets"
    (policy ~width:40 ~model:("Model", Some "") () = "Model");
  (* footer.width.ts: status.text empty admits no status group,
     but its expanded stage still lands *)
  check "statusline empty status expanded lands"
    (policy ~width:40 ~status:("", Some "working hard") ()
     = "working hard");
  check "statusline empty status no expanded empty"
    (policy ~width:40 ~status:("", None) () = "");
  (* splash title: whitespace runs collapse, blank falls back *)
  check "splash title collapse"
    (Mini.splash_title "  hello \n\t world  " false = "hello world");
  check "splash title blank fallback"
    (Mini.splash_title " \n\t " false = "Untitled session"
    && Mini.splash_title "" true = "Untitled session")

(* --- mini form: duplicate custom, answer keeping, advancing --- *)

let () =
  let field ?required ?options ?custom ?default ?url key type_ =
    S.form_field ?required ?options ?custom ?default ?url ~key type_
  in
  let option value : S.form_option =
    { value; label = value; description = None }
  in
  (* formInitialValues custom: a later twin whose default is a
     configured option adds no custom entry, so the earlier
     twin's custom text survives while answers take the last *)
  let dup : S.form =
    {
      id = "f";
      session_id = "s";
      fields =
        [
          field ~custom:true ~options:[ option "a" ]
            ~default:(S.Str "typed") "k" S.F_string;
          field ~custom:true ~options:[ option "a" ]
            ~default:(S.Str "a") "k" S.F_string;
        ];
    }
  in
  let state = S.form_create dup in
  check "mini dup custom stale survives"
    (List.assoc_opt "k" state.custom_text = Some "typed"
    && List.assoc_opt "k" state.answers = Some (S.Str "a"));
  (* formAnswer: defined falsy answers stay (false, 0, "",
     external true); only undefined is omitted *)
  let form : S.form =
    {
      id = "f";
      session_id = "s";
      fields =
        [
          field "b" S.F_boolean;
          field "n" S.F_number;
          field "t" S.F_string;
          field ~url:"https://example.com" "e" S.F_external;
          field "u" S.F_string;
        ];
    }
  in
  let state =
    {
      (S.form_create form) with
      answers =
        [
          ("b", S.Bool false);
          ("n", S.Num 0.);
          ("t", S.Str "");
          ("e", S.Bool true);
        ];
    }
  in
  check "mini answer keeps falsy defined"
    (S.form_answer form state
     = Some
         [
           ("b", S.Bool false);
           ("n", S.Num 0.);
           ("t", S.Str "");
           ("e", S.Bool true);
         ]);
  (* formCommitInput never advances the field *)
  let two : S.form =
    {
      id = "f";
      session_id = "s";
      fields = [ field "a" S.F_string; field "b" S.F_string ];
    }
  in
  let committed = S.form_commit_input (S.form_create two) two "hello" in
  check "mini commit does not advance"
    (committed.field = 0 && not committed.editing
    && List.assoc_opt "a" committed.answers = Some (S.Str "hello"));
  (* formPick advances outside single, stays inside single *)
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
  check "mini pick advances multi-field"
    ((S.form_pick (S.form_create pick_form) pick_form).field = 1);
  let single_form : S.form =
    {
      id = "f";
      session_id = "s";
      fields = [ field ~options:[ option "x" ] "a" S.F_string ];
    }
  in
  check "mini pick stays single"
    ((S.form_pick (S.form_create single_form) single_form).field = 0);
  (* formAcknowledge: not ready is inert, ready advances
     multi-field and stays single *)
  let ext_two : S.form =
    {
      id = "f";
      session_id = "s";
      fields =
        [
          field ~url:"https://example.com" "e" S.F_external;
          field "b" S.F_boolean;
        ];
    }
  in
  let state = S.form_create ext_two in
  check "mini acknowledge not ready inert"
    ((S.form_acknowledge state ext_two).field = 0
    && (S.form_acknowledge state ext_two).answers = []);
  let ready = { state with external_ready = [ "e" ] } in
  check "mini acknowledge ready advances"
    (let next = S.form_acknowledge ready ext_two in
     next.field = 1
     && List.assoc_opt "e" next.answers = Some (S.Bool true));
  let ext_single : S.form =
    {
      id = "f";
      session_id = "s";
      fields = [ field ~url:"https://example.com" "e" S.F_external ];
    }
  in
  let ready =
    { (S.form_create ext_single) with external_ready = [ "e" ] }
  in
  check "mini acknowledge stays single"
    ((S.form_acknowledge ready ext_single).field = 0)

(* --- session form: duplicates, reply, focus, configured commit --- *)

let () =
  let field ?title ?required ?custom ?default ?options ?has_options
      ?when_ ?url key type_ =
    P.make_field ?title ?required ?custom ?default ?options ?has_options
      ?when_ ?url ~key type_
  in
  let view fields = P.create_view ~title:"Q" ~fields in
  (* answered/completed: duplicate keys each validate against
     their own constraints over the shared answer *)
  let dup =
    view
      [
        field ~options:[ ("x", "X", None) ] "k" "string";
        field ~options:[ ("y", "Y", None) ] "k" "string";
      ]
  in
  let dup = { dup with answers = [ ("k", Json.String "x") ] } in
  check "session answered duplicate constraints"
    (P.answered_count dup = 1);
  (* reply carries only active fields' answers: an inactive
     field's stored answer never reaches the reply *)
  let cond : P.when_condition =
    { when_key = "a"; when_op = "eq"; when_value = Json.String "yes" }
  in
  let gated =
    view [ field "a" "string"; field ~when_:[ cond ] "b" "string" ]
  in
  let gated =
    {
      gated with
      answers = [ ("a", Json.String "no"); ("b", Json.String "stale") ];
    }
  in
  check "session reply drops inactive"
    (P.reply_answers gated = [ ("a", Json.String "no") ]);
  (* focus_tab wraps through the review tab both ways; a single
     field pins tab 0 *)
  let two = view [ field "a" "string"; field "b" "string" ] in
  check "session focus wraps"
    ((P.focus_tab two 3).tab = 0 && (P.focus_tab two (-1)).tab = 2
    && (P.focus_tab two 2).tab = 2);
  let single = view [ field "a" "boolean" ] in
  check "session focus single pinned"
    ((P.focus_tab single 1).tab = 0 && (P.focus_tab single (-1)).tab = 0);
  (* commitInput: committing a configured option clears the
     custom text; a free custom value keeps it *)
  let choice =
    field ~custom:true ~options:[ ("x", "X", None) ] "a" "string"
  in
  let commit text =
    let v = { (view [ choice; field "b" "boolean" ]) with text } in
    P.commit_input v
  in
  let committed, ok = commit "x" in
  check "session commit configured clears custom"
    (ok && P.custom_input committed choice = ""
    && P.answer_of committed "a" = Some (Json.String "x"));
  let committed, ok = commit "typed" in
  check "session commit custom keeps text"
    (ok && P.custom_input committed choice = "typed"
    && P.answer_of committed "a" = Some (Json.String "typed"))

let () = print_endline "par625 ok"

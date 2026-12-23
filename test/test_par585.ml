(* par585: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/{sidebar,form}.tsx, feature-plugins/sidebar/*,
   feature-plugins/system/diff-viewer{,-file-tree,-file-menu,
   -image}.tsx + diff-viewer-file-tree-utils.ts,
   component/patch-diff.tsx, util/{diff,form,todo,permission}.ts,
   mini/{form,prompt,permission,session,variant,catalog}.shared.ts,
   mini/{footer.form,footer.width,mono,splash,verbosity,
   runtime.queue,runtime.lifecycle}.tsx/ts, core session/diff.ts,
   cli-rs mini/{splash,shell}.rs + footers/form.rs, ui/form.rs,
   tui plugins/{sidebar_*,diffs/*}.rs).

   Gap fixed: the mini exit splash showed a stored timestamped
   fallback title ("New session - <ISO stamp>", what a resumed
   server session carries) as the session title. splashTitle
   (runtime.lifecycle.ts) / shell.rs close treat that shape as
   no title and read the first prompt in the history ring
   instead, falling back to the stored title only when the
   ring has no non-blank text. The rest of the lane rescanned
   already matching; the pins below lock the fold-summary
   asymmetry, the collapsed-chain expanded head, and form
   validation edges that are easy to regress. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par585: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let any_line needle lines = List.exists (fun line -> contains line needle) lines

let exit_lines ~title ~history =
  let session = Session.create ?title "ses_par585" in
  let state =
    Mini.create
      ~options:
        {
          Mini.default_options with
          mono = true;
          directory = "/tmp";
          version = "2.6.6";
        }
      session
  in
  Mini.exit_splash_lines ~width:80 { state with Mini.history }

(* --- fallback title shape (shell.rs is_fallback_title) --- *)

let () =
  check "fallback new"
    (Mini.is_fallback_title "New session - 2026-11-05T10:20:30.123Z");
  check "fallback child"
    (Mini.is_fallback_title "Child session - 2026-11-05T10:20:30.123Z");
  check "fallback words only"
    (not (Mini.is_fallback_title "New session - today"));
  check "fallback space separator"
    (not (Mini.is_fallback_title "New session - 2026-11-05 10:20:30.123Z"));
  check "fallback short millis"
    (not (Mini.is_fallback_title "New session - 2026-11-05T10:20:30.12Z"));
  check "fallback trailing text"
    (not (Mini.is_fallback_title "New session - 2026-11-05T10:20:30.123Z x"));
  check "fallback real title" (not (Mini.is_fallback_title "Fix the bug"))

(* --- exit splash title selection --- *)

let () =
  let lines =
    exit_lines
      ~title:(Some "New session - 2026-11-05T10:20:30.123Z")
      ~history:[ "fix the parser"; "then ship it" ]
  in
  check "fallback yields to first prompt"
    (any_line "Session  fix the parser" lines);
  check "fallback stamp hidden" (not (any_line "2026-11-05" lines));
  let lines =
    exit_lines
      ~title:(Some "Child session - 2026-11-05T10:20:30.123Z")
      ~history:[ "  "; "\u{85}"; "child prompt" ]
  in
  check "fallback skips blank history"
    (any_line "Session  child prompt" lines);
  let lines =
    exit_lines
      ~title:(Some "New session - 2026-11-05T10:20:30.123Z") ~history:[]
  in
  check "fallback shown without history"
    (any_line "Session  New session - 2026-11-05T10:20:30.123Z" lines);
  let lines =
    exit_lines ~title:(Some "Real title") ~history:[ "fix the parser" ]
  in
  check "real title wins" (any_line "Session  Real title" lines);
  let lines =
    exit_lines ~title:(Some "New session - today")
      ~history:[ "fix the parser" ]
  in
  check "near-fallback title wins"
    (any_line "Session  New session - today" lines);
  (* cli-rs close: the stored title is filtered only for the
     fallback shape, so an empty title stays and reads
     Untitled even with history (TS splashTitle differs) *)
  let lines = exit_lines ~title:(Some "") ~history:[ "fix the parser" ] in
  check "empty title untitled" (any_line "Session  Untitled session" lines);
  let lines = exit_lines ~title:None ~history:[ "fix the parser" ] in
  check "no title reads history" (any_line "Session  fix the parser" lines)

(* --- sidebar fold summaries: MCP shows its summary whenever
       closed (even at <= 2 rows, which still paint), Todo only
       when foldable (> 2) and closed (sidebar/{mcp,todo}.tsx) --- *)

let () =
  let sidebar =
    Tui_sidebar.create_sidebar ~color_enabled:false ~mcp_open:false
      ~mcp:
        [
          { Tui_sidebar.name = "alpha"; status = Tui_sidebar.Connected };
          { Tui_sidebar.name = "beta"; status = Tui_sidebar.Failed };
        ]
      ~todo_open:false
      ~todos:
        [
          { Tui_sidebar.content = "one"; status = Tui_sidebar.Pending };
          { Tui_sidebar.content = "two"; status = Tui_sidebar.Completed };
        ]
      ()
  in
  let mcp = Tui_sidebar.mcp_section ~color:false ~width:42 sidebar in
  check "mcp closed summary at two" (any_line "MCP (1 active, 1 error)" mcp);
  check "mcp rows still paint at two" (any_line "alpha" mcp);
  let todo = Tui_sidebar.todo_section ~color:false ~width:42 sidebar in
  check "todo no summary at two" (not (any_line "remaining" todo));
  check "todo rows paint at two" (any_line "one" todo)

(* --- diff tree: a collapsed chain expands by its head id, not
       by any middle directory (flattenFileTree) --- *)

let () =
  let file name =
    {
      Tui_feature.file = name;
      patch = "";
      additions = 0;
      deletions = 0;
      status = "modified";
    }
  in
  let tree = Tui_feature.build_file_tree [ file "a/b/c/x.txt" ] in
  let rows expanded =
    Tui_feature.flatten_file_tree ~expanded tree
    |> List.map (fun (row : Tui_feature.tree_row) -> row.row_name)
  in
  check "chain collapsed" (rows [] = [ "a/b/c" ]);
  check "chain middle expanded stays shut" (rows [ 1; 2 ] = [ "a/b/c" ]);
  check "chain head expanded opens" (rows [ 0 ] = [ "a/b/c"; "x.txt" ])

(* --- form validation edges (util/form.ts formValidateValue):
       required empty array on a string field, empty option
       list rejecting every answer, multiselect wording --- *)

let () =
  let field =
    Form_present.make_field ~key:"pick" ~required:true
      ~options:[ ("a", "A", None) ] "string"
  in
  let view = Form_present.create_view ~title:"Ask" ~fields:[ field ] in
  let view =
    {
      view with
      Form_present.answers = [ ("pick", Json.Array []) ];
    }
  in
  check "required empty array string field"
    (Form_present.validate_field view field = Some "Answer required");
  let field =
    Form_present.make_field ~key:"pick" ~options:[] ~has_options:true
      "string"
  in
  let view = Form_present.create_view ~title:"Ask" ~fields:[ field ] in
  let view =
    { view with Form_present.answers = [ ("pick", Json.String "a") ] }
  in
  check "empty options reject"
    (Form_present.validate_field view field
    = Some "Select an available option");
  let field =
    Form_present.make_field ~key:"pick" ~required:true
      ~options:[ ("a", "A", None) ] "multiselect"
  in
  let view = Form_present.create_view ~title:"Ask" ~fields:[ field ] in
  let view =
    { view with Form_present.answers = [ ("pick", Json.Array []) ] }
  in
  check "required empty multiselect wording"
    (Form_present.validate_field view field
    = Some "Select at least one option")

let () = print_endline "test_par585 ok"

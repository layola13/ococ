(* par609: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/{context,limit,mcp,todo,footer}.tsx,
   routes/session/sidebar.tsx, component/patch-diff.tsx,
   util/diff.ts, util/form.ts, mini/form.shared.ts,
   mini/footer.form.tsx, and the cli-rs mini footers/form.rs
   twin).

   No provable gap found this pass; the probes below pin
   behaviour the earlier rescans had not locked:
   - sidebar context with cost but no usage (context.tsx Show
     when state() || cost() > 0, tokens rows only under state),
     and usage with neither percent nor cache rows;
   - sidebar MCP collapsed suffix at <= 2 servers (mcp.tsx
     shows " (N active...)" whenever the persisted view is
     closed, rows still render) vs todo, whose suffix needs
     > 2 (todo.tsx);
   - sidebar hit-testing: the footer location row only while
     the footer plugin is enabled, and a collapsed MCP section
     exposing no row hits;
   - diff: a "+++ " line inside a hunk is an added content row,
     not a file header (patch-diff renders hunks only), and the
     gutter digit width reads hunk headers, not body rows;
   - mini form: unsupported order (unknown type before the
     conditional/pattern checks, per cli-rs footers/form.rs),
     a pattern on a non-string field is not unsupported, a lone
     multiselect is not single, and the number placeholder
     ignores a field placeholder (form.shared.ts). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par609: " ^ name)

let contains haystack needle =
  let len = String.length haystack and nlen = String.length needle in
  let rec go i =
    i + nlen <= len && (String.sub haystack i nlen = needle || go (i + 1))
  in
  go 0

let plain_lines sidebar =
  Tui_sidebar.render_sidebar ~color:false ~height:30 sidebar

let any_line sidebar needle =
  List.exists (fun line -> contains line needle) (plain_lines sidebar)

(* --- sidebar context: cost without usage, usage without rows --- *)

let () =
  let cost_only =
    Tui_sidebar.create_sidebar ~cost:1.5 ~color_enabled:false ()
  in
  check "cost-only context header" (any_line cost_only "Context");
  check "cost-only spent row" (any_line cost_only "$1.50 spent");
  check "cost-only no tokens row" (not (any_line cost_only "tokens"));
  check "cost-only no used row" (not (any_line cost_only "% used"));
  let usage_only =
    Tui_sidebar.create_sidebar ~tokens:1234 ~color_enabled:false ()
  in
  check "usage tokens grouped" (any_line usage_only "1,234 tokens");
  check "usage no percent row" (not (any_line usage_only "% used"));
  check "usage no cached row" (not (any_line usage_only "cached"));
  check "usage no spent row" (not (any_line usage_only "spent"));
  let empty = Tui_sidebar.create_sidebar ~color_enabled:false () in
  check "empty context hidden" (not (any_line empty "Context"))

(* --- sidebar MCP/todo collapsed suffix asymmetry at <= 2 --- *)

let () =
  let mcp =
    [
      { Tui_sidebar.name = "alpha"; status = Tui_sidebar.Connected };
      { Tui_sidebar.name = "beta"; status = Tui_sidebar.Failed };
    ]
  in
  let closed =
    Tui_sidebar.create_sidebar ~mcp ~mcp_open:false ~color_enabled:false ()
  in
  check "mcp closed at two keeps suffix"
    (any_line closed "MCP (1 active, 1 error)");
  check "mcp closed at two keeps rows" (any_line closed "alpha");
  check "mcp closed at two no fold arrow" (not (any_line closed "▶ MCP"));
  let todos =
    [
      { Tui_sidebar.content = "one"; status = Tui_sidebar.Pending };
      { Tui_sidebar.content = "two"; status = Tui_sidebar.Completed };
    ]
  in
  let todo_closed =
    Tui_sidebar.create_sidebar ~todos ~todo_open:false ~color_enabled:false
      ()
  in
  check "todo closed at two no suffix"
    (not (any_line todo_closed "remaining"));
  check "todo closed at two keeps rows" (any_line todo_closed "[ ] one")

(* --- sidebar hit-testing --- *)

let () =
  let with_dir =
    Tui_sidebar.create_sidebar ~directory:"/tmp/proj" ~color_enabled:false ()
  in
  check "location hit at footer row"
    (Tui_sidebar.sidebar_hit ~width:42 ~height:30 with_dir ~x:3 ~y:28
    = Tui_sidebar.Hit_location);
  let footer_off =
    {
      with_dir with
      Tui_sidebar.disabled_sections = [ "opencode.sidebar.footer" ];
    }
  in
  check "location dead when footer disabled"
    (Tui_sidebar.sidebar_hit ~width:42 ~height:30 footer_off ~x:3 ~y:28
    = Tui_sidebar.Hit_none);
  let many_mcp =
    List.init 3 (fun i ->
        {
          Tui_sidebar.name = "srv" ^ string_of_int i;
          status = Tui_sidebar.Connected;
        })
  in
  let collapsed =
    Tui_sidebar.create_sidebar ~mcp:many_mcp ~mcp_open:false
      ~color_enabled:false ()
  in
  (* head is blank + title + blank, so the MCP header is row 3;
     collapsed, the next row is not a server row hit *)
  check "collapsed mcp header hit"
    (Tui_sidebar.sidebar_hit ~width:42 ~height:30 collapsed ~x:3 ~y:3
    = Tui_sidebar.Hit_mcp_header);
  check "collapsed mcp no row hit"
    (match
       Tui_sidebar.sidebar_hit ~width:42 ~height:30 collapsed ~x:3 ~y:4
     with
    | Tui_sidebar.Hit_mcp_row _ -> false
    | _ -> true)

(* --- diff: header-like added line inside a hunk, gutter digits --- *)

let () =
  let patch =
    "--- a/f\n+++ b/f\n@@ -1,2 +1,2 @@\n ctx\n+++ b/not-a-header\n"
  in
  let lines =
    Tui_message.diff_lines ~color:false ~view:Tui_message.Unified ~width:40
      patch
  in
  check "added header-like line is content"
    (List.exists (fun line -> contains line "++ b/not-a-header") lines);
  check "file headers not rendered"
    (not (List.exists (fun line -> contains line "--- a/f") lines));
  (* gutter reads headers only: body rows past the declared
     counts do not widen it (patch-diff.tsx minDigits) *)
  check "gutter from header ends"
    (Tui_util.diff_gutter_digits "@@ -98,2 +9,2 @@\n ctx\n+x\n+y\n+z\n" = 2);
  check "gutter floor one"
    (Tui_util.diff_gutter_digits "@@ -1 +1 @@\n-x\n+y\n" = 1);
  check "gutter no hunk" (Tui_util.diff_gutter_digits "plain text\n" = 1)

(* --- mini form unsupported order / single / placeholder --- *)

let () =
  let form fields =
    { Mini_service.id = "f"; session_id = "s"; fields }
  in
  let unknown_conditional =
    Mini_service.form_field ~key:"k" ~conditional:true
      (Mini_service.F_unknown "color")
  in
  check "unknown type before conditional"
    (Mini_service.form_unsupported (form [ unknown_conditional ])
    = Some "Field type color is not supported in Mini yet.");
  let number_pattern =
    Mini_service.form_field ~key:"n" ~pattern:"^x$"
      Mini_service.F_number
  in
  check "pattern on number supported"
    (Mini_service.form_unsupported (form [ number_pattern ]) = None);
  let multi =
    Mini_service.form_field ~key:"m"
      ~options:
        [ { Mini_service.value = "a"; label = "A"; description = None } ]
      Mini_service.F_multiselect
  in
  check "lone multiselect not single"
    (not (Mini_service.form_single (form [ multi ])));
  let number_placeholder =
    Mini_service.form_field ~key:"n" ~placeholder:"custom hint"
      Mini_service.F_number
  in
  check "number placeholder ignores field placeholder"
    (Mini_service.form_placeholder (Some number_placeholder)
    = "Enter a number");
  let string_placeholder =
    Mini_service.form_field ~key:"s" ~placeholder:"custom hint"
      Mini_service.F_string
  in
  check "string placeholder honoured"
    (Mini_service.form_placeholder (Some string_placeholder)
    = "custom hint");
  check "no field placeholder"
    (Mini_service.form_placeholder None = "Enter a number")

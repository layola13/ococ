open Ocaml_opencode_lib

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then false
    else if String.sub haystack i n = needle then true
    else go (i + 1)
  in
  n = 0 || go 0

let join lines = String.concat "\n" lines

let () =
  (* layout constants (ui/layout.ts) *)
  assert (Tui_sidebar.sidebar_width = 42);
  assert (Tui_sidebar.tabs_compact_breakpoint = 12);
  assert (Tui_sidebar.tabs_fit_vertically 106);
  assert (not (Tui_sidebar.tabs_fit_vertically 105));
  assert (Tui_sidebar.clamp_tabs_width 100 200 = 72);
  assert (Tui_sidebar.clamp_tabs_width 1 200 = 5);
  assert (Tui_sidebar.money 1234.5 = "$1,234.50");
  assert (Tui_sidebar.group_thousands 1234567 = "1,234,567");
  (* sidebar: title, context/cost, limit, mcp, todo, directory *)
  let sidebar =
    Tui_sidebar.create_sidebar ~title:"Fix the parser" ~tokens:123456
      ~percent:42 ~cost:1.25 ~limit_left:9.5
      ~mcp:
        [
          { Tui_sidebar.name = "github"; status = Tui_sidebar.Connected };
          { Tui_sidebar.name = "linear"; status = Tui_sidebar.Failed };
        ]
      ~todos:
        [
          { Tui_sidebar.content = "Write code"; status = Tui_sidebar.Completed };
          { Tui_sidebar.content = "Run tests"; status = Tui_sidebar.In_progress };
        ]
      ~directory:"~/proj:main" ~color_enabled:false ()
  in
  let lines = Tui_sidebar.render_sidebar ~height:30 sidebar in
  assert (List.length lines = 30);
  List.iter
    (fun line -> assert (Tui.text_width line = 42))
    lines;
  let text = join lines in
  assert (contains text "  Fix the parser");
  assert (contains text "Context");
  assert (contains text "123,456 tokens");
  assert (contains text "42% used");
  assert (contains text "$1.25 spent");
  assert (contains text "Limit");
  assert (contains text "$9.50 remaining");
  assert (contains text "MCP");
  assert (contains text "• github");
  assert (contains text "Connected");
  assert (contains text "Error");
  assert (contains text "Todo");
  assert (contains text "[✓] Write code");
  assert (contains text "[•] Run tests");
  assert (contains text "~/proj:main");
  (* section order: Context, Limit, MCP, Todo (builtins.ts) *)
  let pos needle =
    let rec go i =
      if String.sub text i (String.length needle) = needle then i
      else go (i + 1)
    in
    go 0
  in
  assert (pos "Context" < pos "Limit");
  assert (pos "Limit" < pos "MCP");
  assert (pos "MCP" < pos "Todo");
  (* empty sidebar sections are hidden *)
  let bare =
    Tui_sidebar.create_sidebar ~color_enabled:false ()
    |> Tui_sidebar.render_sidebar ~height:10
    |> join
  in
  assert (not (contains bare "Context"));
  assert (not (contains bare "Todo"));
  assert (contains bare "Untitled session");
  (* token usage detail (user 2026-12-30): default expanded,
     accordion fold hides rows, header keeps total+cost *)
  let detail : Tui_sidebar.usage_detail =
    {
      u_thoughts = 7;
      u_tools = 11;
      u_edits = 3;
      u_turns = 2;
      u_input = 10000.;
      u_output = 2000.;
      u_reasoning = 500.;
      u_cache_read = 30000.;
      u_cache_write = 1000.;
      u_cost = 1.25;
      u_costs = [ (Token_price.USD, 1.25) ];
      u_models =
        [
          {
            model_name = "anyrouter/gpt-6.1-sol";
            steps = 12;
            model_cost = 1.0;
            model_currency = Token_price.USD;
            model_priced = false;
            m_input = 8000.;
            m_output = 1500.;
            m_reasoning = 500.;
            m_cache_read = 30000.;
            m_cache_write = 1000.;
          };
          {
            model_name = "opencode/iceman";
            steps = 3;
            model_cost = 0.25;
            model_currency = Token_price.USD;
            model_priced = false;
            m_input = 2000.;
            m_output = 500.;
            m_reasoning = 0.;
            m_cache_read = 0.;
            m_cache_write = 0.;
          };
        ];
      u_subagents = [];
      u_compactions = [];
    }
  in
  let usage_sidebar =
    Tui_sidebar.create_sidebar ~usage_detail:detail
      ~color_enabled:false ()
  in
  assert usage_sidebar.Tui_sidebar.usage_open;
  let usage_text =
    join (Tui_sidebar.render_sidebar ~height:40 usage_sidebar)
  in
  assert (contains usage_text "Token usage");
  assert (contains usage_text "Input 10,000");
  assert (contains usage_text "Output 2,000");
  assert (contains usage_text "Reasoning 500");
  assert (contains usage_text "Cache read 30,000");
  assert (contains usage_text "Cache write 1,000");
  assert (contains usage_text "Cache rate 73.2%");
  assert (contains usage_text "Cost $1.25");
  assert (contains usage_text "Models");
  assert (contains usage_text "anyrouter/gpt-6.1-sol");
  assert (contains usage_text "Steps 12");
  assert (contains usage_text "In 8,000");
  let folded = Tui_sidebar.toggle_usage usage_sidebar in
  assert (not folded.Tui_sidebar.usage_open);
  let folded_text =
    join (Tui_sidebar.render_sidebar ~height:40 folded)
  in
  assert (contains folded_text "Token usage");
  assert (contains folded_text "43,500");
  assert (not (contains folded_text "Input 10,000"));
  assert (not (contains folded_text "Models"));
  (* fold persistence round-trip in an isolated file *)
  let usage_path =
    Filename.temp_file "ococ-usage-open" ".json"
  in
  assert (Tui_sidebar.load_usage_open ~path:usage_path ());
  Tui_sidebar.save_usage_open ~path:usage_path false;
  assert (not (Tui_sidebar.load_usage_open ~path:usage_path ()));
  Tui_sidebar.save_usage_open ~path:usage_path true;
  assert (Tui_sidebar.load_usage_open ~path:usage_path ());
  Sys.remove usage_path;
  (* per-model fold (user 2027-01-02): only the current model
     defaults expanded, the rest fold to a summary row; a
     click override toggles either way *)
  let current_sidebar =
    Tui_sidebar.create_sidebar ~usage_detail:detail
      ~current_model:"opencode/iceman" ~color_enabled:false ()
  in
  let current_text =
    join (Tui_sidebar.render_sidebar ~height:40 current_sidebar)
  in
  assert (contains current_text "\u{25b6} anyrouter/gpt-6.1-sol");
  assert (contains current_text "(12 \u{00b7} $1.00)");
  assert (not (contains current_text "In 8,000"));
  assert (contains current_text "\u{25bc} opencode/iceman");
  assert (contains current_text "Steps 3");
  let opened =
    Tui_sidebar.toggle_usage_model current_sidebar
      "anyrouter/gpt-6.1-sol"
  in
  let opened_text =
    join (Tui_sidebar.render_sidebar ~height:40 opened)
  in
  assert (contains opened_text "\u{25bc} anyrouter/gpt-6.1-sol");
  assert (contains opened_text "In 8,000");
  let closed_current =
    Tui_sidebar.toggle_usage_model opened "opencode/iceman"
  in
  let closed_text =
    join (Tui_sidebar.render_sidebar ~height:40 closed_current)
  in
  assert (contains closed_text "\u{25b6} opencode/iceman");
  assert (not (contains closed_text "Steps 3"));
  (* no current model known: first row anchors expanded *)
  assert (contains usage_text "\u{25bc} anyrouter/gpt-6.1-sol");
  assert (contains usage_text "\u{25b6} opencode/iceman");
  assert (not (contains usage_text "Steps 3"));
  (* Subagents detail inside Token usage (user 2027-01-01):
     per-agent rows under Models, own Cost + agent rows =
     Family cost, foldable, agent row click opens the child *)
  let agent id label steps cost input output cache_read :
      Tui_sidebar.usage_agent =
    {
      agent_id = id;
      agent_label = label;
      agent_steps = steps;
      agent_costs = [ (Token_price.USD, cost) ];
      a_input = input;
      a_output = output;
      a_reasoning = 0.;
      a_cache_read = cache_read;
      a_cache_write = 0.;
    }
  in
  let sub_detail =
    {
      detail with
      Tui_sidebar.u_subagents =
        [
          agent "ses_child1" "General: scan host" 10 0.75 1000. 400.
            9000.;
          agent "ses_child2" "Explore: find files" 4 0.5 500. 200.
            4500.;
        ];
    }
  in
  let sub_sidebar =
    Tui_sidebar.create_sidebar ~usage_detail:sub_detail
      ~color_enabled:false ()
  in
  let sub_lines =
    Tui_sidebar.render_sidebar ~height:60 sub_sidebar
  in
  let sub_text = join sub_lines in
  assert (contains sub_text "Cost $1.25");
  assert (contains sub_text "Family cost $2.50");
  assert (contains sub_text "\u{25bc} Subagents (2 \u{00b7} $1.25)");
  assert (contains sub_text "General: scan host");
  assert (contains sub_text "Steps 10 \u{00b7} Cost $0.75");
  assert (contains sub_text "In 1,000 \u{00b7} Out 400");
  assert (contains sub_text "Cache rate 90.0%");
  assert (contains sub_text "Explore: find files");
  let sub_row_of needle =
    let rec go i = function
      | [] -> assert false
      | line :: rest -> if contains line needle then i else go (i + 1) rest
    in
    go 0 sub_lines
  in
  (* model row hit still lands with the Family row inserted *)
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:60 sub_sidebar ~x:4
      ~y:(sub_row_of "anyrouter/gpt-6.1-sol")
    = Tui_sidebar.Hit_usage_model "anyrouter/gpt-6.1-sol");
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:60 sub_sidebar ~x:2
      ~y:(sub_row_of "Subagents (2")
    = Tui_sidebar.Hit_usage_subagents_fold);
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:60 sub_sidebar ~x:4
      ~y:(sub_row_of "General: scan host")
    = Tui_sidebar.Hit_subagent_row "ses_child1");
  let sub_folded = Tui_sidebar.toggle_usage_subagents sub_sidebar in
  assert (not sub_folded.Tui_sidebar.usage_subagents_open);
  let sub_folded_text =
    join (Tui_sidebar.render_sidebar ~height:60 sub_folded)
  in
  assert (contains sub_folded_text "\u{25b6} Subagents (2");
  assert (not (contains sub_folded_text "General: scan host"));
  assert (contains sub_folded_text "Models");
  (* no subagents: no section, no Family row *)
  assert (not (contains usage_text "Family cost"));
  assert (not (contains usage_text "Subagents ("));
  (* --- Token usage Subagents detail (user 2027-01-01):
     descendant histories aggregate per agent, nested rows
     separate, own + rows = family, no double count --- *)
  let step cost input output cache_read =
    Message.assistant_text ~agent:"general"
      ~model:
        { Message.id = "m1"; providerID = "prov"; variant = None }
      ~cost
      ~tokens:
        {
          Message.input;
          output;
          reasoning = 0.;
          cache_read;
          cache_write = 0.;
        }
      "done"
  in
  let histories =
    [
      ("ses_child", [ step 0.75 1000. 400. 9000.; step 0.25 500. 100. 4500. ]);
      ("ses_grand", [ step 0.5 250. 50. 2250. ]);
    ]
  in
  let root = Session.create_new () in
  let entry id ?parent_id ~cost () =
    Tui_dialog.make_session_entry ~id ?parent_id ~cost ~title:id ()
  in
  let sessions =
    [
      entry root.Session.id ~cost:1.25 ();
      Tui_dialog.make_session_entry ~id:"ses_child"
        ~parent_id:root.Session.id ~cost:1.0 ~agent:"General"
        ~title:"scan host" ~updated_ms:100L ();
      Tui_dialog.make_session_entry ~id:"ses_grand"
        ~parent_id:"ses_child" ~cost:0.5 ~agent:"Explore"
        ~title:"find files" ~updated_ms:100L ();
      entry "ses_other" ~cost:10.0 ();
    ]
  in
  let own = Tui_wiring.usage_detail_of_history [ step 1.25 2000. 500. 0. ] in
  let agg_detail =
    Tui_wiring.attach_subagent_usage ~sessions
      ~session_history:(fun id -> List.assoc_opt id histories)
      root own
  in
  (match agg_detail with
   | Some d ->
       assert (d.Tui_sidebar.u_cost = 1.25);
       assert (List.length d.u_subagents = 2);
       let child = List.hd d.u_subagents in
       assert (child.agent_id = "ses_child");
       assert (child.agent_label = "General: scan host");
       assert (child.agent_steps = 2);
       assert (child.a_input = 1500. && child.a_output = 500.);
       assert (child.a_cache_read = 13500.);
       let grand = List.nth d.u_subagents 1 in
       assert (grand.agent_id = "ses_grand");
       assert (grand.agent_label = "  Explore: find files");
       let rows_cost =
         List.fold_left
           (fun acc (a : Tui_sidebar.usage_agent) ->
             acc
             +. List.fold_left (fun x (_, v) -> x +. v) 0.
                  a.agent_costs)
           0. d.u_subagents
       in
       assert (rows_cost = 1.5);
       assert (d.u_cost +. rows_cost = 2.75)
   | None -> assert false);
  (* no descendants: detail unchanged, no rows *)
  let agg_detail =
    Tui_wiring.attach_subagent_usage
      ~sessions:[ entry root.Session.id ~cost:1.25 () ]
      ~session_history:(fun _ -> None) root own
  in
  (match agg_detail with
   | Some d -> assert (d.u_subagents = [])
   | None -> assert false);
  (* activity counts + session id in Context (user
     2026-12-31): under cached, counts row then full id,
     wrapping (never truncating the id away) when narrow *)
  let context_sidebar =
    Tui_sidebar.create_sidebar ~tokens:157366
      ~cached_percent:"99.9" ~usage_detail:detail
      ~session_id:"ses_0123456789abcdefghijklmnop"
      ~host_rows:[ [ ("CPU 16%", Tui_sidebar.Host_ok) ] ]
      ~color_enabled:false ()
  in
  let context_text =
    join (Tui_sidebar.render_sidebar ~height:40 context_sidebar)
  in
  assert (contains context_text "157,366 tokens");
  assert (contains context_text "99.9% cached");
  assert (contains context_text "7 thoughts");
  assert (contains context_text "11 tools");
  assert (contains context_text "3 edits");
  assert (contains context_text "turns");
  assert (contains context_text "ses_0123456789abcdefghijklmnop");
  let pos_in haystack needle =
    let rec go i =
      if String.sub haystack i (String.length needle) = needle
      then i
      else go (i + 1)
    in
    go 0
  in
  assert (pos_in context_text "99.9% cached" < pos_in context_text "7 thoughts");
  assert (pos_in context_text "7 thoughts" < pos_in context_text "ses_0123");
  assert (pos_in context_text "ses_0123" < pos_in context_text "Host");
  (* Host above Token usage (user 2026-12-31) *)
  assert (pos_in context_text "Context" < pos_in context_text "Host");
  assert (pos_in context_text "Host" < pos_in context_text "Token usage");
  (* header hit-testing (user 2026-12-31): clicking the ▼
     glyph column (x=2, after the 2-cell padding) or the title
     text folds; the hit rows must match the painted rows,
     lock row included *)
  let context_lines =
    Tui_sidebar.render_sidebar ~height:40 context_sidebar
  in
  let row_of needle =
    let rec go i = function
      | [] -> -1
      | line :: rest ->
          if contains line needle then i else go (i + 1) rest
    in
    go 0 context_lines
  in
  let host_row = row_of "▼ Host" in
  let usage_row = row_of "▼ Token usage" in
  assert (host_row > 0 && usage_row > host_row);
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:40 context_sidebar
      ~x:2 ~y:host_row
    = Tui_sidebar.Hit_host_header);
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:40 context_sidebar
      ~x:6 ~y:host_row
    = Tui_sidebar.Hit_host_header);
  (* Token usage header (user 2026-12-31): the ▼ glyph folds,
     the title text opens the token price panel *)
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:40 context_sidebar
      ~x:2 ~y:usage_row
    = Tui_sidebar.Hit_usage_fold);
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:40 context_sidebar
      ~x:6 ~y:usage_row
    = Tui_sidebar.Hit_usage_title);
  (* model name rows open that model's prices; body rows and
     the Models label do not *)
  let model_row = row_of "anyrouter/gpt-6.1-sol" in
  assert (model_row > usage_row);
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:40 context_sidebar
      ~x:6 ~y:model_row
    = Tui_sidebar.Hit_usage_model "anyrouter/gpt-6.1-sol");
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:40 context_sidebar
      ~x:6 ~y:(row_of "opencode/iceman")
    = Tui_sidebar.Hit_usage_model "opencode/iceman");
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:40 context_sidebar
      ~x:6 ~y:(row_of "Models")
    = Tui_sidebar.Hit_none);
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:40 context_sidebar
      ~x:6 ~y:(model_row + 1)
    = Tui_sidebar.Hit_none);
  (* the row below a header is body, not the header *)
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:40 context_sidebar
      ~x:2 ~y:(host_row + 1)
    = Tui_sidebar.Hit_none);
  (* fold toggle round-trip through the hit result *)
  let host_folded = Tui_sidebar.toggle_host context_sidebar in
  assert (not host_folded.Tui_sidebar.host_open);
  assert (
    contains
      (join (Tui_sidebar.render_sidebar ~height:40 host_folded))
      "▶ Host");
  assert (Tui_sidebar.toggle_host host_folded).Tui_sidebar.host_open;
  (* cached-percent color bands (user 2026-12-31), boundaries
     inclusive at the band floor; below 50 stays muted *)
  let theme = context_sidebar.Tui_sidebar.theme in
  let band percent =
    Tui_sidebar.cache_percent_color context_sidebar percent
  in
  assert (band 99.9 = theme.Tui_theme.text_feedback_success.base);
  assert (band 90. = theme.Tui_theme.text_feedback_success.base);
  assert (band 89.9 = theme.Tui_theme.text_feedback_warning.base);
  assert (band 80. = theme.Tui_theme.text_feedback_warning.base);
  assert (band 79.9 = Tui_theme.hue_get theme.Tui_theme.hue.orange 400);
  assert (band 70. = Tui_theme.hue_get theme.Tui_theme.hue.orange 400);
  assert (band 69.9 = theme.Tui_theme.text_feedback_error.base);
  assert (band 60. = theme.Tui_theme.text_feedback_error.base);
  assert (band 59.9 = Tui_theme.hue_get theme.Tui_theme.hue.purple 400);
  assert (band 50. = Tui_theme.hue_get theme.Tui_theme.hue.purple 400);
  assert (band 49.9 = theme.Tui_theme.text_muted);
  assert (band 0. = theme.Tui_theme.text_muted);
  (* Cache rate rows (total + per-model) share the bands:
     92.3% renders in the success green *)
  let rate_detail =
    {
      detail with
      Tui_sidebar.u_input = 1000.;
      u_cache_read = 12000.;
      u_cache_write = 0.;
      u_models =
        [
          {
            Tui_sidebar.model_name = "m";
            steps = 1;
            model_cost = 0.;
            model_currency = Token_price.USD;
            model_priced = false;
            m_input = 1000.;
            m_output = 0.;
            m_reasoning = 0.;
            m_cache_read = 12000.;
            m_cache_write = 0.;
          };
        ];
    }
  in
  let rate_text =
    join
      (Tui_sidebar.render_sidebar ~height:40
         (Tui_sidebar.create_sidebar ~usage_detail:rate_detail
            ~color_enabled:true ()))
  in
  assert (contains rate_text "Cache rate 92.3%");
  let green = theme.Tui_theme.text_feedback_success.base in
  let green_sgr =
    Printf.sprintf "38;2;%d;%d;%d" green.Tui_theme.r green.Tui_theme.g
      green.Tui_theme.b
  in
  assert (contains rate_text green_sgr);
  (* scrollbar (user 2026-12-31): visible track + thumb in
     the last column only while content overflows, thumb
     moves with the wheel offset; thumb is the thin right
     half block, never the full block (user 2027-01-02) *)
  assert (not (contains context_text "│"));
  assert (not (contains context_text "\u{2590}"));
  assert (not (contains context_text "█"));
  let tall_sidebar =
    Tui_sidebar.create_sidebar
      ~todos:
        (List.init 30 (fun i ->
             {
               Tui_sidebar.content = "task " ^ string_of_int i;
               status = Tui_sidebar.Pending;
             }))
      ~color_enabled:false ()
  in
  let tall_lines =
    Tui_sidebar.render_sidebar ~width:30 ~height:20 tall_sidebar
  in
  List.iter
    (fun line -> assert (Tui.text_width line = 30))
    tall_lines;
  let tall_text = join tall_lines in
  assert (contains tall_text "│");
  assert (contains tall_text "\u{2590}");
  assert (not (contains tall_text "█"));
  (* thumb/track paint the theme scrollbar token tinted
     toward the sidebar background, not at full strength *)
  let bar_text =
    join
      (Tui_sidebar.render_sidebar ~width:30 ~height:20
         { tall_sidebar with color_enabled = true })
  in
  let sgr_of c =
    Printf.sprintf "38;2;%d;%d;%d" c.Tui_theme.r c.Tui_theme.g
      c.Tui_theme.b
  in
  assert (
    contains bar_text
      (sgr_of
         (Tui_theme.tint theme.background_raised_base
            theme.scrollbar_base 0.58)));
  assert (
    contains bar_text
      (sgr_of
         (Tui_theme.tint theme.background_raised_base
            theme.scrollbar_base 0.25)));
  let first_thumb lines =
    let rec go i = function
      | [] -> -1
      | line :: rest ->
          if contains line "\u{2590}" then i else go (i + 1) rest
    in
    go 0 lines
  in
  let scrolled =
    Tui_sidebar.scroll_sidebar ~width:30 ~body_height:14 ~delta:5
      tall_sidebar
  in
  assert (scrolled.Tui_sidebar.scroll = 5);
  assert (
    first_thumb
      (Tui_sidebar.render_sidebar ~width:30 ~height:20 scrolled)
    > first_thumb tall_lines);
  assert (
    (Tui_sidebar.scroll_sidebar ~width:30 ~body_height:14
       ~delta:(-99) scrolled)
      .Tui_sidebar.scroll
    = 0);
  (* narrow ~30-col sidebar like the screenshot: rows wrap,
     no line overflows, the full id survives across rows and
     Host is not squeezed out *)
  let narrow_lines =
    Tui_sidebar.render_sidebar ~width:30 ~height:40 context_sidebar
  in
  List.iter
    (fun line -> assert (Tui.text_width line = 30))
    narrow_lines;
  let narrow_text = join narrow_lines in
  assert (contains narrow_text "thoughts");
  assert (contains narrow_text "turns");
  assert (contains narrow_text "ses_0123456789abcdefghijk");
  assert (contains narrow_text "lmnop");
  assert (contains narrow_text "Host");
  (* switching session updates the id row *)
  let switched =
    { context_sidebar with
      Tui_sidebar.session_id = Some "ses_ffffffffffffffffffffffff" }
  in
  let switched_text =
    join (Tui_sidebar.render_sidebar ~height:40 switched)
  in
  assert (contains switched_text "ses_ffffffffffffffffffffffff");
  assert (not (contains switched_text "ses_0123"));
  (* collapsed todo/mcp summaries when more than 2 *)
  let collapsed =
    Tui_sidebar.create_sidebar ~todo_open:false ~mcp_open:false
      ~todos:
        [
          { Tui_sidebar.content = "a"; status = Tui_sidebar.Pending };
          { Tui_sidebar.content = "b"; status = Tui_sidebar.In_progress };
          { Tui_sidebar.content = "c"; status = Tui_sidebar.Completed };
        ]
      ~mcp:
        [
          { Tui_sidebar.name = "a"; status = Tui_sidebar.Connected };
          { Tui_sidebar.name = "b"; status = Tui_sidebar.Failed };
          { Tui_sidebar.name = "c"; status = Tui_sidebar.Needs_auth };
        ]
      ~color_enabled:false ()
    |> Tui_sidebar.render_sidebar ~height:20
    |> join
  in
  assert (contains collapsed "▶ Todo (2 remaining)");
  assert (contains collapsed "▶ MCP (1 active, 2 errors)");
  (* onboarding card only at height >= 22 *)
  let onboarding =
    Tui_sidebar.create_sidebar ~onboarding:true ~color_enabled:false ()
  in
  assert
    (contains
       (join (Tui_sidebar.render_sidebar ~height:30 onboarding))
       "Getting started");
  assert
    (not
       (contains
          (join (Tui_sidebar.render_sidebar ~height:20 onboarding))
          "Getting started"));
  (* sidebar toggle + overlay close rule *)
  let sidebar = Tui_sidebar.create_sidebar ~color_enabled:false () in
  let sidebar =
    Tui_sidebar.step_sidebar ~total_width:200 ~tabs_width:42 sidebar
      Tui_sidebar.Leader_b
  in
  assert (not sidebar.visible);
  let sidebar =
    Tui_sidebar.step_sidebar ~total_width:200 ~tabs_width:42 sidebar
      Tui_sidebar.Leader_b
  in
  assert sidebar.visible;
  let wide =
    Tui_sidebar.step_sidebar ~total_width:200 ~tabs_width:42 sidebar
      Tui_sidebar.Escape
  in
  assert wide.visible;
  let narrow =
    Tui_sidebar.step_sidebar ~total_width:150 ~tabs_width:42 sidebar
      Tui_sidebar.Escape
  in
  assert (not narrow.visible);
  (* session tabs model *)
  let tabs =
    [
      Tui_sidebar.make_tab ~title:"First" ~detail:"proj" "ses_1";
      Tui_sidebar.make_tab ~title:"Second" ~detail:"proj ⎇ feat"
        ~unread:Tui_sidebar.Activity "ses_2";
      Tui_sidebar.make_tab "ses_3";
    ]
  in
  assert (Tui_sidebar.tab_title (List.nth tabs 2) = "Untitled session");
  assert (
    Tui_sidebar.tab_detail ~project:"proj" ~current:(Some "feat")
      ~default_branch:(Some "main") ~worktree:true
    = "proj ⎇ feat");
  assert (
    Tui_sidebar.tab_detail ~project:"proj" ~current:(Some "main")
      ~default_branch:(Some "main") ~worktree:true
    = "proj");
  let state =
    Tui_sidebar.create_tabs ~color_enabled:false tabs "ses_1"
  in
  let rendered = Tui_sidebar.render_tabs ~height:12 state in
  assert (List.length rendered = 12);
  let text = join rendered in
  assert (contains text "   First");
  assert (contains text " • Second");
  assert (contains text "proj ⎇ feat");
  (* next/previous wrap, unread jump, digit select *)
  let state, action = Tui_sidebar.step_tabs state Tui_sidebar.Ctrl_tab in
  assert (action = Tui_sidebar.Activate "ses_2");
  let state, _ = Tui_sidebar.step_tabs state Tui_sidebar.Ctrl_tab in
  assert (state.active = "ses_3");
  let state, _ = Tui_sidebar.step_tabs state Tui_sidebar.Ctrl_tab in
  assert (state.active = "ses_1");
  let state, _ =
    Tui_sidebar.step_tabs state Tui_sidebar.Alt_shift_down
  in
  assert (state.active = "ses_2");
  (* digit select is the ordinal in stored order *)
  let state, _ =
    Tui_sidebar.step_tabs state (Tui_sidebar.Leader_digit 1)
  in
  assert (state.active = "ses_1");
  let state, _ =
    Tui_sidebar.step_tabs state (Tui_sidebar.Leader_digit 2)
  in
  assert (state.active = "ses_2");
  (* close selects the history previous, reopen restores position *)
  let state, action = Tui_sidebar.step_tabs state Tui_sidebar.Leader_w in
  assert (action = Tui_sidebar.Closed "ses_2");
  assert (state.active = "ses_1");
  assert (List.length state.tabs = 2);
  let state, action =
    Tui_sidebar.step_tabs state Tui_sidebar.Ctrl_shift_t
  in
  assert (action = Tui_sidebar.Reopened "ses_2");
  assert (state.active = "ses_2");
  assert (List.map (fun t -> t.Tui_sidebar.session_id) state.tabs
          = [ "ses_1"; "ses_2"; "ses_3" ]);
  (* move + history *)
  let moved = Tui_sidebar.move_tab state.tabs "ses_1" 2 in
  assert ((List.nth moved 2).session_id = "ses_1");
  let state, _ = Tui_sidebar.step_tabs state Tui_sidebar.Ctrl_tab in
  let state, _ = Tui_sidebar.step_tabs state Tui_sidebar.Ctrl_tab in
  (* cycle from ses_2: ses_3 then ses_1, order unchanged *)
  assert (state.active = "ses_1");
  (* compact rail shows the search control *)
  let compact =
    Tui_sidebar.render_tabs ~width:5 ~height:10 state |> join
  in
  assert (contains compact "⌕");
  (* composer: order, busy default, switch, close, hints *)
  assert (
    Tui_sidebar.busy_tab ~scripts:1 ~images:0 ~videos:0 ~subagents:2 ~shells:1
    = Tui_sidebar.Subagents);
  assert (
    Tui_sidebar.busy_tab ~scripts:1 ~images:0 ~videos:0 ~subagents:0
      ~shells:1
    = Tui_sidebar.Jobs);
  assert (
    Tui_sidebar.busy_tab ~scripts:0 ~images:0 ~videos:0 ~subagents:0 ~shells:1
    = Tui_sidebar.Shell);
  let composer =
    Tui_sidebar.create_composer ~open_:true
      ~registered:
        [ Tui_sidebar.Shell; Tui_sidebar.Subagents; Tui_sidebar.Jobs ]
      ~entries:
        [
          (Tui_sidebar.Subagents, [ "explore: find files" ]);
          (Tui_sidebar.Shell, [ "ls -la" ]);
        ]
      ~color_enabled:false ()
  in
  assert (composer.active_tab = Tui_sidebar.Subagents);
  let text =
    Tui_sidebar.render_composer ~width:60 composer |> join
  in
  assert (contains text "Subagents  Shell  Scripts");
  assert (contains text "esc");
  assert (contains text "explore: find files");
  assert (contains text "interrupt ctrl+d");
  assert (contains text "tabs ←/→");
  let composer, _ = Tui_sidebar.step_composer composer Tui_sidebar.Right in
  assert (composer.active_tab = Tui_sidebar.Shell);
  let composer, action =
    Tui_sidebar.step_composer composer Tui_sidebar.Return
  in
  assert (action = Tui_sidebar.Select_entry (Tui_sidebar.Shell, 0));
  let composer, action =
    Tui_sidebar.step_composer composer Tui_sidebar.Ctrl_d
  in
  assert (action = Tui_sidebar.Interrupt_entry (Tui_sidebar.Shell, 0));
  let composer, _ = Tui_sidebar.step_composer composer Tui_sidebar.Left in
  assert (composer.active_tab = Tui_sidebar.Subagents);
  let composer, action =
    Tui_sidebar.step_composer composer Tui_sidebar.Composer_escape
  in
  assert (action = Tui_sidebar.Close_composer);
  assert (not composer.open_);
  assert (Tui_sidebar.render_composer ~width:60 composer = []);
  (* empty composer tab text *)
  let empty =
    Tui_sidebar.create_composer ~open_:true ~color_enabled:false ()
  in
  assert
    (contains
       (join (Tui_sidebar.render_composer ~width:60 empty))
       "No active subagents");
  (* sidebar lock (user 2026-12-30): locked ignores width/config
     auto-hide, lock row renders state, layout persists it *)
  let locked =
    Tui_sidebar.create_sidebar ~locked:true ~color_enabled:false ()
  in
  assert
    (Tui_sidebar.sidebar_shown ~is_child:false ~config_hide:true
       ~wide:false locked);
  assert
    (contains
       (join (Tui_sidebar.render_sidebar ~height:20 locked))
       "Sidebar locked");
  let unlocked =
    Tui_sidebar.create_sidebar ~color_enabled:false ()
  in
  assert
    (not
       (Tui_sidebar.sidebar_shown ~is_child:false ~config_hide:true
          ~wide:false unlocked));
  assert
    (contains
       (join (Tui_sidebar.render_sidebar ~height:20 unlocked))
       "Lock sidebar");
  assert
    ((Tui_sidebar.layout_of_json
        (Some (Json.parse_exn "{\"sidebarLocked\":true}")))
       .Tui_sidebar.sidebar_locked);
  (* token prices (user 2026-12-31): per-million rates, tier
     judged on the step context, reasoning at the output
     rate, input is non-cached only (no double count) *)
  let price : Token_price.price =
    {
      currency = Token_price.CNY;
      base =
        { input = 0.96; output = 4.8; cache_read = 0.048;
          cache_write = 1.2 };
      tier =
        Some
          ( 272000.,
            { input = 1.92; output = 7.2; cache_read = 0.096;
              cache_write = 2.4 } );
      source = Token_price.Manual;
      fetched_at = None;
    }
  in
  let close a b = abs_float (a -. b) < 1e-9 in
  (* below tier: (100k*.96 + (10k+5k)*4.8 + 100k*.048 + 0)/1e6 *)
  assert
    (close
       (Token_price.step_cost price ~input:100000. ~output:10000.
          ~reasoning:5000. ~cache_read:100000. ~cache_write:0.)
       ((100000. *. 0.96 +. 15000. *. 4.8 +. 100000. *. 0.048)
       /. 1_000_000.));
  (* context exactly at the threshold stays on base rates;
     one token over takes the tier for the whole step *)
  assert
    (close
       (Token_price.step_cost price ~input:72000. ~output:0.
          ~reasoning:0. ~cache_read:200000. ~cache_write:0.)
       ((72000. *. 0.96 +. 200000. *. 0.048) /. 1_000_000.));
  assert
    (close
       (Token_price.step_cost price ~input:72001. ~output:0.
          ~reasoning:0. ~cache_read:200000. ~cache_write:0.)
       ((72001. *. 1.92 +. 200000. *. 0.096) /. 1_000_000.));
  (* no tier: base rates at any context *)
  assert
    (close
       (Token_price.step_cost
          { price with tier = None }
          ~input:1_000_000. ~output:0. ~reasoning:0. ~cache_read:0.
          ~cache_write:0.)
       0.96);
  (* numeric input validation *)
  assert (Token_price.parse_amount "0.96" = Some 0.96);
  assert (Token_price.parse_amount " 272,000 " = Some 272000.);
  assert (Token_price.parse_amount "" = None);
  assert (Token_price.parse_amount "-1" = None);
  assert (Token_price.parse_amount "abc" = None);
  assert (Token_price.amount_text 0.048 = "0.048");
  assert (Token_price.amount_text 272000. = "272000");
  (* money: currency symbol, grouping, sub-cent *)
  assert (Token_price.format_money Token_price.CNY 1234.5 = "¥1,234.50");
  assert (Token_price.format_money Token_price.USD 0.001 = "<$0.01");
  assert (Token_price.format_money Token_price.USD 0. = "$0.00");
  (* totals never add ¥ and $ together *)
  assert
    (Token_price.format_totals
       [ (Token_price.USD, 5.); (Token_price.CNY, 12.34) ]
     = "¥12.34 + $5.00");
  assert (Token_price.format_totals [] = "$0.00");
  assert
    (Token_price.format_totals [ (Token_price.CNY, 3.) ] = "¥3.00");
  (* persistence round-trip + clear restores catalog (empty) *)
  let price_path = Filename.temp_file "ococ-token-prices" ".json" in
  Sys.remove price_path;
  assert (Token_price.load ~path:price_path () = []);
  Token_price.save ~path:price_path
    (Token_price.set [] "cxu-4-subq/group/model" price);
  (match
     Token_price.find (Token_price.load ~path:price_path ())
       "cxu-4-subq/group/model"
   with
   | Some loaded ->
       assert (loaded.currency = Token_price.CNY);
       assert (close loaded.base.input 0.96);
       assert (close loaded.base.cache_read 0.048);
       (match loaded.tier with
        | Some (threshold, rates) ->
            assert (close threshold 272000.);
            assert (close rates.output 7.2)
        | None -> assert false)
   | None -> assert false);
  Token_price.save ~path:price_path
    (Token_price.remove (Token_price.load ~path:price_path ())
       "cxu-4-subq/group/model");
  assert (Token_price.load ~path:price_path () = []);
  Sys.remove price_path;
  (* OpenRouter fetch (user 2026-12-31): filter variants /
     aliases / sentinels / non-text, vendor quotas in
     endpoint order, $/token -> $/M, overrides -> tier,
     time-of-day overrides ignored, manual never
     overwritten, normalized matching, cache round-trip *)
  let or_model id prompt completion extra =
    Printf.sprintf
      {|{"id":%s,"name":%s,"architecture":{"output_modalities":["text"]},"pricing":{"prompt":%s,"completion":%s%s}}|}
      (Json.to_string (Json.String id)) (Json.to_string (Json.String id))
      (Json.to_string (Json.String prompt))
      (Json.to_string (Json.String completion)) extra
  in
  let or_body =
    "{\"data\":["
    ^ String.concat ","
        [
          or_model "openai/gpt-test" "0.000002" "0.00001"
            {|,"input_cache_read":"0.0000002","overrides":[{"min_prompt_tokens":272000,"prompt":"0.000004","completion":"0.00002","input_cache_read":"0.0000004"},{"utc_days":["saturday"],"prompt":"0.000001","completion":"0.000005"}]|};
          or_model "openai/gpt-test:free" "0" "0" "";
          or_model "~openai/gpt-latest" "0.000001" "0.000002" "";
          or_model "openrouter/auto" "-1" "-1" "";
          or_model "anthropic/claude-test-4.5" "0.000003" "0.000015" "";
          or_model "unknown-vendor/model-x" "0.000001" "0.000002" "";
          {|{"id":"google/gemini-image","architecture":{"output_modalities":["text","image"]},"pricing":{"prompt":"0.000001","completion":"0.000002"}}|};
        ]
    ^ "]}"
  in
  (match Token_price.openrouter_top100 ~fetched_at:1000. or_body with
   | Error _ -> assert false
   | Ok (total, entries) ->
       assert (total = 7);
       assert (List.length entries = 3);
       (match entries with
        | [ gpt; claude; _unknown ] ->
            assert (gpt.or_id = "openai/gpt-test");
            assert (close gpt.or_price.base.input 2.);
            assert (close gpt.or_price.base.output 10.);
            assert (close gpt.or_price.base.cache_read 0.2);
            assert (close gpt.or_price.base.cache_write 0.);
            assert (gpt.or_price.currency = Token_price.USD);
            assert (gpt.or_price.source = Token_price.Openrouter);
            (match gpt.or_price.tier with
             | Some (threshold, rates) ->
                 assert (close threshold 272000.);
                 assert (close rates.input 4.);
                 assert (close rates.output 20.)
             | None -> assert false);
            assert (claude.or_id = "anthropic/claude-test-4.5");
            (* merge keeps manual, replaces fetched *)
            let manual_store =
              Token_price.set [] "openai/gpt-test"
                { price with currency = Token_price.CNY }
            in
            let merged, added, skipped =
              Token_price.merge_openrouter manual_store entries
            in
            assert (added = 2 && skipped = 1);
            (match Token_price.find merged "openai/gpt-test" with
             | Some kept ->
                 assert (kept.source = Token_price.Manual);
                 assert (kept.currency = Token_price.CNY)
             | None -> assert false);
            (* normalized match: relay wrapper + dated suffix *)
            (match
               Token_price.find_for_model merged
                 "cxu-relay/claude-test-4-5-20250929"
             with
             | Some matched -> assert (close matched.base.input 3.)
             | None -> assert false);
            assert (
              Token_price.find_for_model merged "cxu-relay/nope-1" = None);
            (* gateway key provider/group/model + MMDD date
               suffix (user 2026-12-31 Gateway Stats $0):
               group must not glue onto the model name *)
            let gw_store =
              Token_price.set []
                "deepseek/deepseek-v4.1-flash"
                { price with
                  currency = Token_price.USD;
                  base =
                    { Token_price.input = 1.; output = 2.;
                      cache_read = 0.1; cache_write = 1. } }
            in
            (match
               Token_price.find_for_model gw_store
                 "adaptionlabs/default/deepseek-v4.1-flash-1017"
             with
             | Some matched -> assert (close matched.base.input 1.)
             | None -> assert false);
            (* a glued version number is not a date *)
            assert (
              Token_price.find_for_model gw_store
                "adaptionlabs/default/deepseek-v4.1-flash1017"
              = None);
            (* cache round-trip *)
            let cache_path =
              Filename.temp_file "ococ-openrouter-prices" ".json"
            in
            Sys.remove cache_path;
            Token_price.save_openrouter_cache ~path:cache_path
              ~fetched_at:1000. entries;
            (match Token_price.load_openrouter_cache ~path:cache_path () with
             | Some (fetched_at, cached) ->
                 assert (close fetched_at 1000.);
                 assert (List.length cached = 3)
             | None -> assert false);
            Sys.remove cache_path
        | _ -> assert false));
  assert (
    match Token_price.openrouter_top100 ~fetched_at:0. "not json" with
    | Error _ -> true
    | Ok _ -> false);
  (* auto-refresh (user 2026-12-31): stale triggers, fresh
     does not fetch, failure keeps old prices + backoff,
     manual never overwritten *)
  assert (Token_price.cache_stale ~now:100000. None);
  assert (not (Token_price.cache_stale ~now:100000. (Some 99999.)));
  assert (
    Token_price.cache_stale ~now:(100000. +. 90000.) (Some 100000.));
  let dir = Filename.temp_file "ococ-or-auto" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let cache_path = Filename.concat dir "openrouter-prices.json" in
  let state_path = Filename.concat dir "openrouter-prices-state.json" in
  let store_path = Filename.concat dir "token-prices.json" in
  let fetched_entries =
    match Token_price.openrouter_top100 ~fetched_at:200000. or_body with
    | Ok (_, entries) -> entries
    | Error _ -> assert false
  in
  (* manual price in store must survive the refresh *)
  Token_price.save ~path:store_path
    (Token_price.set [] "openai/gpt-test"
       { price with currency = Token_price.CNY });
  let fetch_calls = ref 0 in
  let mock_fetch () =
    incr fetch_calls;
    Ok (7, 200000., fetched_entries)
  in
  (* missing cache: spawns, merges, manual kept *)
  assert (
    Token_price.maybe_auto_refresh ~cache_path ~state_path ~store_path
      ~now:200000. ~fetch:mock_fetch ());
  let rec wait_done tries =
    if !fetch_calls = 0 && tries > 0 then (
      Thread.delay 0.05;
      wait_done (tries - 1))
  in
  wait_done 40;
  Thread.delay 0.2;
  assert (!fetch_calls = 1);
  (match
     Token_price.find (Token_price.load ~path:store_path ())
       "openai/gpt-test"
   with
   | Some kept -> assert (kept.source = Token_price.Manual)
   | None -> assert false);
  assert (Token_price.load_openrouter_cache ~path:cache_path () <> None);
  (* fresh cache: no fetch *)
  assert (
    not
      (Token_price.maybe_auto_refresh ~cache_path ~state_path ~store_path
         ~now:200100. ~fetch:mock_fetch ()));
  assert (!fetch_calls = 1);
  (* failure: old prices kept, error recorded, backoff *)
  let failing_fetch () =
    incr fetch_calls;
    Error "network down"
  in
  (match
     Token_price.run_auto_refresh ~cache_path ~state_path ~store_path
       ~now:300000. ~fetch:failing_fetch ()
   with
   | Error message -> assert (message = "network down")
   | Ok _ -> assert false);
  assert (Token_price.load_openrouter_cache ~path:cache_path () <> None);
  (match Token_price.load_refresh_state ~path:state_path () with
   | state -> assert (state.last_error = Some "network down"));
  (* within 6h backoff + stale cache: still no spawn *)
  assert (
    not
      (Token_price.maybe_auto_refresh ~cache_path ~state_path ~store_path
         ~now:300100. ~fetch:mock_fetch ()));
  List.iter Sys.remove [ cache_path; state_path; store_path ];
  Unix.rmdir dir;
  (* sidebar renders hand-set currency totals + per-model *)
  let priced_detail =
    {
      detail with
      Tui_sidebar.u_cost = 0.25;
      u_costs = [ (Token_price.CNY, 12.34); (Token_price.USD, 0.25) ];
      u_models =
        [
          {
            Tui_sidebar.model_name = "cxu-4-subq/group/model";
            steps = 23;
            model_cost = 12.34;
            model_currency = Token_price.CNY;
            model_priced = true;
            m_input = 406753.;
            m_output = 69311.;
            m_reasoning = 33993.;
            m_cache_read = 37470976.;
            m_cache_write = 0.;
          };
        ];
    }
  in
  let priced_text =
    join
      (Tui_sidebar.render_sidebar ~height:40
         (Tui_sidebar.create_sidebar ~usage_detail:priced_detail
            ~color_enabled:false ()))
  in
  assert (contains priced_text "Cost ¥12.34 + $0.25");
  assert (contains priced_text "Steps 23");
  assert (contains priced_text "Cost ¥12.34");

  (* compaction history (user 2026-12-31): last 3, newest
     first, title + time, in/out, fold, copy/jump hits *)
  let comp_entry id hour summary : Tui_sidebar.compaction_entry =
    {
      comp_id = id;
      comp_time_ms =
        Int64.of_float
          (Unix.mktime
             {
               Unix.tm_sec = 0;
               tm_min = 11;
               tm_hour = hour;
               tm_mday = 31;
               tm_mon = 11;
               tm_year = 126;
               tm_wday = 0;
               tm_yday = 0;
               tm_isdst = false;
             }
           |> fst
           |> fun t -> t *. 1000.);
      comp_input = 168100.;
      comp_output = 3500.;
      comp_summary = summary;
    }
  in
  let comp_detail =
    {
      detail with
      Tui_sidebar.u_compactions =
        [
          comp_entry "msg_c3" 18 "summary three";
          comp_entry "msg_c2" 17 "summary two";
          comp_entry "msg_c1" 16 "summary one";
        ];
    }
  in
  let comp_sidebar =
    Tui_sidebar.create_sidebar ~title:"humanoc fix"
      ~usage_detail:comp_detail ~color_enabled:false ()
  in
  let comp_lines =
    Tui_sidebar.render_sidebar ~height:60 comp_sidebar
  in
  let comp_text = join comp_lines in
  assert (contains comp_text "\u{25bc} Compaction");
  assert (contains comp_text "humanoc fix \u{00b7} 2026-12-31 18:11");
  assert (contains comp_text "168.1K in \u{00b7} 3.5K out");
  let cpos needle =
    let rec go i =
      if String.sub comp_text i (String.length needle) = needle then i
      else go (i + 1)
    in
    go 0
  in
  assert (cpos "Token usage" < cpos "Compaction");
  assert (cpos "18:11" < cpos "17:11");
  assert (cpos "17:11" < cpos "16:11");
  (* copy text: title + time first line, then summary verbatim *)
  assert (
    Tui_sidebar.compaction_copy_text ~title:"humanoc fix"
      (List.hd comp_detail.u_compactions)
    = "humanoc fix \u{00b7} 2026-12-31 18:11\n\nsummary three");
  (* hits: header folds, glyph copies, entry body jumps *)
  let row_of needle =
    let rec go i = function
      | [] -> assert false
      | line :: rest -> if contains line needle then i else go (i + 1) rest
    in
    go 0 comp_lines
  in
  let header_row = row_of "\u{25bc} Compaction" in
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:60 comp_sidebar ~x:2
      ~y:header_row
    = Tui_sidebar.Hit_compaction_fold);
  let entry_row = row_of "18:11" in
  (match
     Tui_sidebar.sidebar_hit ~width:42 ~height:60 comp_sidebar ~x:2
       ~y:entry_row
   with
   | Tui_sidebar.Hit_compaction_copy entry ->
       assert (entry.comp_id = "msg_c3")
   | _ -> assert false);
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:60 comp_sidebar ~x:10
      ~y:entry_row
    = Tui_sidebar.Hit_compaction_jump "msg_c3");
  (* fold hides entries, header keeps the count; copied check *)
  let folded = Tui_sidebar.toggle_compaction comp_sidebar in
  assert (not folded.Tui_sidebar.compaction_open);
  let folded_text =
    join (Tui_sidebar.render_sidebar ~height:60 folded)
  in
  assert (contains folded_text "\u{25b6} Compaction (3)");
  assert (not (contains folded_text "18:11"));
  let copied_text =
    join
      (Tui_sidebar.render_sidebar ~height:60
         { comp_sidebar with compaction_copied = Some "msg_c3" })
  in
  assert (contains copied_text "\u{2713} humanoc fix");
  (* no compaction: section hidden entirely *)
  assert (not (contains usage_text "\u{25bc} Compaction"));
  (* fold persistence round-trip, same store as usage *)
  let comp_path = Filename.temp_file "ococ-compact-open" ".json" in
  Tui_sidebar.save_compaction_open ~path:comp_path false;
  assert (not (Tui_sidebar.load_compaction_open ~path:comp_path ()));
  Tui_sidebar.save_compaction_open ~path:comp_path true;
  assert (Tui_sidebar.load_compaction_open ~path:comp_path ());
  Sys.remove comp_path;
  (* Subagents activity (user 2027-01-01): shown only while
     activity > 0, foldable, spinner animates (YOYO), rows
     hit-test to their child session, done rows check-marked *)
  let activity status =
    {
      Tui_sidebar.sub_id = "ses_child1";
      sub_label = "General: fix parser";
      sub_status = status;
      sub_elapsed = "1m 2s";
      sub_tool = Some "bash";
      sub_done_until = 0.;
    }
  in
  let sub_sidebar frame =
    Tui_sidebar.create_sidebar ~title:"Root" ~tokens:100
      ~subagents:[ activity Tui_sidebar.Sub_running ]
      ~subagent_frame:frame ~color_enabled:false ()
  in
  let sub_text frame =
    join (Tui_sidebar.render_sidebar ~height:30 (sub_sidebar frame))
  in
  assert (contains (sub_text 0) "\u{25bc} Subagents");
  assert (contains (sub_text 0) "(1 active)");
  assert (contains (sub_text 0) "General: fix parser");
  assert (contains (sub_text 0) "1m 2s");
  assert (contains (sub_text 0) "bash");
  (* spinner frame moves, and YOYO reverses instead of wrapping *)
  assert (sub_text 0 <> sub_text 1);
  assert (
    Tui_sidebar.subagent_spinner_glyph 9
    <> Tui_sidebar.subagent_spinner_glyph 10);
  assert (
    Tui_sidebar.subagent_spinner_glyph 10
    = Tui_sidebar.subagent_spinner_glyph 8);
  (* zero activity hides the section entirely *)
  let idle_text =
    join
      (Tui_sidebar.render_sidebar ~height:30
         (Tui_sidebar.create_sidebar ~title:"Root" ~tokens:100
            ~color_enabled:false ()))
  in
  assert (not (contains idle_text "Subagents"));
  (* fold: header keeps count, rows hide *)
  let folded_sub = Tui_sidebar.toggle_subagents (sub_sidebar 0) in
  assert (not folded_sub.Tui_sidebar.subagents_open);
  let folded_sub_text =
    join (Tui_sidebar.render_sidebar ~height:30 folded_sub)
  in
  assert (contains folded_sub_text "\u{25b6} Subagents");
  assert (contains folded_sub_text "(1 active)");
  assert (not (contains folded_sub_text "General: fix parser"));
  (* hit: header folds, row opens the child session *)
  let sub_lines =
    Tui_sidebar.render_sidebar ~height:30 (sub_sidebar 0)
  in
  let row_of_sub needle =
    let rec go i = function
      | [] -> failwith ("row not found: " ^ needle)
      | line :: rest -> if contains line needle then i else go (i + 1) rest
    in
    go 0 sub_lines
  in
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:30 (sub_sidebar 0) ~x:2
      ~y:(row_of_sub "Subagents")
    = Tui_sidebar.Hit_subagents_header);
  assert (
    Tui_sidebar.sidebar_hit ~width:42 ~height:30 (sub_sidebar 0) ~x:4
      ~y:(row_of_sub "General: fix parser")
    = Tui_sidebar.Hit_subagent_row "ses_child1");
  (* done row: check mark, no tool *)
  let done_text =
    join
      (Tui_sidebar.render_sidebar ~height:30
         (Tui_sidebar.create_sidebar ~title:"Root" ~tokens:100
            ~subagents:[ activity Tui_sidebar.Sub_done ]
            ~color_enabled:false ()))
  in
  assert (contains done_text "\u{2713} General: fix parser");
  assert (contains done_text "(0 active)");
  (* fold persistence round-trip *)
  let sub_path = Filename.temp_file "ococ-subagents-open" ".json" in
  Tui_sidebar.save_subagents_open ~path:sub_path false;
  assert (not (Tui_sidebar.load_subagents_open ~path:sub_path ()));
  Tui_sidebar.save_subagents_open ~path:sub_path true;
  assert (Tui_sidebar.load_subagents_open ~path:sub_path ());
  Sys.remove sub_path;
  print_endline "test_tui_sidebar ok"

(* Sidebar feeding: title fallback, Context from last assistant
   model limit, Limit row for selected model, Todo from last
   completed todowrite, MCP rows, directory:branch, refresh
   preserves visible/open state. Original sections only:
   Context, Limit, MCP, Todo + footer onboarding/directory
   (plugin/builtins.ts); no LSP/files/diff section. *)

open Ocaml_opencode_lib

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "mock"; id = "mock-1"; variant = None }

let tokens : Message.tokens =
  { input = 44735.; output = 10.; reasoning = 0.; cache_read = 0.; cache_write = 0. }

let () =
  let session =
    Session.create ~time_created:1_767_225_600_000L "ses_sidebar"
  in
  ignore
    (Session.add_message session
       (Message.User
          {
            base = { id = "msg_u"; metadata = None; time_created = 1L; extra = [] };
            text = "hi";
            files = None;
            agents = None;
            skills = None;
          }));
  let todo_tool =
    Message.Tool
      {
        id = "tool_1";
        name = "todowrite";
        executed = None;
        native = None;
        state =
          Message.Completed
            {
              input =
                [
                  ( "todos",
                    Message.Array
                      [
                        Message.Object
                          [
                            ("content", Message.String "Wire sidebar");
                            ("status", Message.String "in_progress");
                          ];
                        Message.Object
                          [
                            ("content", Message.String "Verify wide");
                            ("status", Message.String "pending");
                          ];
                      ] );
                ];
              content = [];
              metadata = None;
            };
        time_created = 2L;
        time_ran = Some 2L;
        time_completed = Some 3L;
      }
  in
  let tool name id =
    Message.Tool
      {
        id;
        name;
        executed = None;
        native = None;
        state =
          Message.Completed
            { input = []; content = []; metadata = None };
        time_created = 2L;
        time_ran = Some 2L;
        time_completed = Some 3L;
      }
  in
  let reasoning =
    Message.Reasoning
      {
        text = "thinking";
        native = None;
        time_created = Some 2L;
        time_completed = Some 3L;
      }
  in
  ignore
    (Session.add_message session
       (Message.assistant ~agent:"build" ~model ~tokens ~cost:0.
          [
            reasoning;
            reasoning;
            todo_tool;
            tool "edit" "tool_2";
            tool "apply_patch" "tool_3";
            tool "read" "tool_4";
            tool "grep" "tool_5";
          ]));
  ignore
    (Session.add_message session
       (Message.User
          {
            base =
              {
                id = "msg_u2";
                metadata = None;
                time_created = 4L;
                extra = [];
              };
            text = "again";
            files = None;
            agents = None;
            skills = None;
          }));
  let usage_view =
    Tui_dialogs.Usage_limits_view
      {
        description = "";
        rows =
          [
            Tui_dialogs.usage_row ~value:"mock/mock-1" ~title:"Mock One"
              ~footer:"$12.50 left" ();
            Tui_dialogs.usage_row ~value:"other/x" ~title:"Other"
              ~footer:"$1.00 left" ~footer_danger:true ();
          ];
      }
  in
  let sidebar =
    Tui_wiring.sidebar_of ~context_limits:[ ("mock/mock-1", 1_000_000) ]
      ~usage_view ~provider:"mock" ~model:"mock-1"
      ~mcp_servers:
        [
          {
            Tui_dialogs.name = "sa-vm";
            status = "connected";
            error = None;
            integration_id = None;
          };
        ]
      ~directory:"/tmp" ~theme:Tui_theme.default ~color_enabled:false
      session
  in
  let text =
    Tui_sidebar.render_sidebar ~height:40 sidebar |> String.concat "\n"
  in
  assert (contains text "New session - ");
  assert (contains text "Context");
  assert (contains text "44,745 tokens");
  assert (contains text "4% used");
  assert (contains text "Limit");
  assert (contains text "$12.50 remaining");
  assert (contains text "MCP");
  assert (contains text "sa-vm");
  assert (contains text "Connected");
  assert (contains text "Todo");
  assert (contains text "[•] Wire sidebar");
  assert (contains text "[ ] Verify wide");
  assert (contains text "/tmp");
  (* activity counts + session id (user 2026-12-31): 2
     reasoning, 5 tools (todowrite/edit/apply_patch/read/
     grep), 2 edits (edit+apply_patch only), 2 user turns *)
  assert (contains text "2 thoughts");
  assert (contains text "5 tools");
  assert (contains text "2 edits");
  assert (contains text "turns");
  assert (contains text "ses_sidebar");
  assert (sidebar.Tui_sidebar.session_id = Some "ses_sidebar");
  (match sidebar.Tui_sidebar.usage_detail with
   | Some d ->
       assert (d.Tui_sidebar.u_thoughts = 2);
       assert (d.u_tools = 5);
       assert (d.u_edits = 2);
       assert (d.u_turns = 2)
   | None -> assert false);
  (* refresh preserves toggle/open state *)
  let previous = { sidebar with visible = false; mcp_open = false } in
  let refreshed =
    Tui_wiring.sidebar_of ~previous ~directory:"/tmp"
      ~theme:Tui_theme.default ~color_enabled:false session
  in
  assert (not refreshed.visible);
  assert (not refreshed.mcp_open);
  (* collapsed MCP summary shows even with <= 2 servers *)
  let collapsed =
    Tui_sidebar.render_sidebar ~height:40
      { sidebar with mcp_open = false }
    |> String.concat "\n"
  in
  assert (contains collapsed "MCP (1 active)");
  print_endline "test_sidebar ok"

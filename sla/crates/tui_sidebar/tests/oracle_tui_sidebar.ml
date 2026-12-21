(* Oracle for the tui_sidebar SLA port: compiles the real
   lib/tui_sidebar.ml + lib/json.ml + lib/tui_theme.ml +
   lib/tui_util.ml verbatim (copied by the run script) against
   scripted faces in oracle_src/ (Tui text helpers verbatim,
   Global_paths state dir injected via TSB_STATE). Storage
   cases use real files under /tmp/ae8-tsb, mirrored by the
   SLA harness world table. *)

open Tui_sidebar

let esc s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '\n' then Buffer.add_string buf "\\n"
      else if c = '\r' then Buffer.add_string buf "\\r"
      else if c = '\t' then Buffer.add_string buf "\\t"
      else if code < 32 || code > 126 then
        Buffer.add_string buf (Printf.sprintf "\\x%02x" code)
      else Buffer.add_char buf c)
    s;
  Buffer.contents buf

let out tag value = Printf.printf "%s|%s\n" tag (esc value)
let out_i tag n = out tag (string_of_int n)
let out_b tag b = out tag (if b then "1" else "0")

let out_lines tag lines =
  out_i (tag ^ ".count") (List.length lines);
  List.iteri (fun i line -> out (Printf.sprintf "%s.%d" tag i) line) lines

let unread_s = function
  | None -> "-"
  | Some Activity -> "activity"
  | Some Error_unread -> "error"

let attention_s = function
  | None -> "-"
  | Some Attention_permission -> "permission"
  | Some Attention_question -> "question"

let tab_s t =
  String.concat ":"
    [
      t.session_id;
      (match t.title with None -> "-" | Some title -> title);
      t.detail;
      unread_s t.unread;
      (if t.busy then "busy" else "-");
      attention_s t.attention;
      (if t.draft then "draft" else "-");
    ]

let out_tabs tag tabs =
  out_i (tag ^ ".count") (List.length tabs);
  List.iteri (fun i t -> out (Printf.sprintf "%s.%d" tag i) (tab_s t)) tabs

let out_closed tag closed =
  out_i (tag ^ ".count") (List.length closed);
  List.iteri
    (fun i (entry : closed_tab) ->
      out (Printf.sprintf "%s.%d" tag i)
        (tab_s entry.tab ^ "@" ^ string_of_int entry.index))
    closed

let out_history tag (h : tab_history) =
  out (tag ^ ".entries") (String.concat "," h.entries);
  out_i (tag ^ ".index") h.index

let out_state tag (state : tabs_state) =
  out_tabs (tag ^ ".tabs") state.tabs;
  out (tag ^ ".active") state.active;
  out_closed (tag ^ ".closed") state.closed;
  out_history (tag ^ ".history") state.history

let action_s = function
  | Activate id -> "activate:" ^ id
  | Closed id -> "closed:" ^ id
  | Reopened id -> "reopened:" ^ id
  | No_tab_action -> "none"

let out_action tag (state, action) =
  out (tag ^ ".action") (action_s action);
  out_state tag state

let hit_s = function
  | Hit_mcp_header -> "mcp_header"
  | Hit_todo_header -> "todo_header"
  | Hit_mcp_row name -> "mcp_row:" ^ name
  | Hit_none -> "none"

let composer_tab_s = function
  | Subagents -> "subagents"
  | Shell -> "shell"
  | Scripts -> "scripts"
  | Terminals -> "terminals"

let out_composer tag (c : composer) =
  out_b (tag ^ ".open") c.open_;
  out (tag ^ ".registered")
    (String.concat "," (List.map composer_tab_s c.registered));
  out (tag ^ ".active") (composer_tab_s c.active_tab);
  out_b (tag ^ ".chosen") c.chosen;
  out_i (tag ^ ".selected") c.selected;
  let dump_entries name entries =
    out_i (tag ^ "." ^ name ^ ".count") (List.length entries);
    List.iteri
      (fun i (id, lines) ->
        out
          (Printf.sprintf "%s.%s.%d" tag name i)
          (composer_tab_s id ^ "=" ^ String.concat "," lines))
      entries
  in
  dump_entries "entries" c.entries;
  dump_entries "entry_ids" c.entry_ids

let composer_action_s = function
  | Composer_continue -> "continue"
  | Close_composer -> "close"
  | Select_entry (id, index) ->
      "select:" ^ composer_tab_s id ^ ":" ^ string_of_int index
  | Interrupt_entry (id, index) ->
      "interrupt:" ^ composer_tab_s id ^ ":" ^ string_of_int index

let root = "/tmp/ae8-tsb"

let write_file path content =
  let channel = open_out_bin path in
  output_string channel content;
  close_out channel

let read_file_opt path =
  try
    let channel = open_in_bin path in
    let text = really_input_string channel (in_channel_length channel) in
    close_in channel;
    Some text
  with _ -> None

let out_file tag path =
  match read_file_opt path with
  | Some text -> out tag text
  | None -> out tag "<missing>"

let section_layout () =
  out_i "const.sidebar_width" sidebar_width;
  out_i "const.tabs_compact_width" tabs_compact_width;
  out_i "const.tabs_compact_breakpoint" tabs_compact_breakpoint;
  out_i "const.sidebar_max_width" sidebar_max_width;
  out_i "const.content_min_width" content_min_width;
  out_i "const.content_preferred_width" content_preferred_width;
  out_i "const.panel_split_min_width" panel_split_min_width;
  out_i "const.closed_tab_limit" closed_tab_limit;
  List.iter
    (fun total ->
      out_b
        (Printf.sprintf "fit.default.%d" total)
        (tabs_fit_vertically total);
      List.iter
        (fun width ->
          out_b
            (Printf.sprintf "fit.%d.%d" width total)
            (tabs_fit_vertically ~width total);
          out_i
            (Printf.sprintf "clamp_tabs.%d.%d" width total)
            (clamp_tabs_width width total);
          out_i
            (Printf.sprintf "clamp_pane.%d.%d" width total)
            (clamp_pane_width width total))
        [ -5; 0; 1; 5; 12; 24; 42; 72; 100; 500 ])
    [ -10; 0; 1; 44; 64; 100; 106; 107; 120; 200; 1000 ]

let section_text () =
  let samples =
    [
      "";
      "hello";
      "hello world foo bar";
      "a  double  space";
      "supercalifragilisticexpialidocious word";
      "line one\nline two is longer here\n\nfourth";
      "trailing space ";
      " leading";
      "世界你好世界你好";
      "mixed 世界 text with wide chars ok";
      "emoji 🎉🎉🎉 party time now";
      "tab\there and there";
      "x";
      "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    ]
  in
  List.iteri
    (fun i s ->
      out_i (Printf.sprintf "text_width.%d" i) (text_width s);
      List.iter
        (fun width ->
          (* width 1 with wide graphemes never terminates in
             the real wrap/wrap_chars (truncate returns "");
             see GAPS AE8-tui_sidebar-3 *)
          if width <> 1 then begin
            out_lines (Printf.sprintf "wrap.%d.%d" i width) (wrap width s);
            out_lines
              (Printf.sprintf "wrap_chars.%d.%d" i width)
              (wrap_chars width s)
          end;
          out (Printf.sprintf "truncate.%d.%d" i width) (truncate width s);
          out (Printf.sprintf "pad.%d.%d" i width) (pad width s))
        [ -1; 0; 1; 2; 5; 10; 20; 42 ])
    samples;
  List.iter
    (fun n -> out (Printf.sprintf "group.%d" n) (group_thousands n))
    [ 0; 1; 12; 999; 1000; 12345; 1234567; -1; -999; -1000; -123456789;
      2147483647 ];
  List.iter
    (fun amount ->
      out (Printf.sprintf "money.%g" amount) (money amount))
    [ 0.; 0.001; 0.004; 0.005; 0.01; 0.125; 1.; 1.005; 1.015; 2.5;
      12.345; 1234.56; 1234567.891; -0.01; -1.5; -1234.565; 999999.999;
      0.994; 0.995 ];
  List.iter
    (fun status ->
      out "todo_marker" (todo_marker status))
    [ Pending; In_progress; Completed; Cancelled ];
  List.iter
    (fun status -> out "mcp_label" (mcp_status_label status))
    [ Connected; Pending_mcp; Failed; Disabled; Needs_auth ]

let mcp_fixture =
  [
    { name = "alpha"; status = Connected };
    { name = "beta-server-with-a-very-long-name-here"; status = Failed };
    { name = "gamma"; status = Pending_mcp };
    { name = "delta"; status = Needs_auth };
    { name = "epsilon"; status = Disabled };
  ]

let todo_fixture =
  [
    { content = "write the port"; status = Completed };
    { content = "run the differential and fix every diff"; status = In_progress };
    { content = "ship it"; status = Pending };
    { content = "old idea that was dropped entirely"; status = Cancelled };
    { content = "世界 todo with wide text wrapping around"; status = Pending };
  ]

let rich_sidebar () =
  create_sidebar ~title:"Fix the sidebar rendering bug in session view"
    ~tokens:123456 ~percent:42 ~cost:12.345 ~limit_left:3.5
    ~mcp:mcp_fixture ~todos:todo_fixture ~onboarding:true
    ~directory:"/home/user/projects/opencode:main" ()

let section_sidebar () =
  let variants =
    [
      ("default", create_sidebar ());
      ("rich", rich_sidebar ());
      ("hidden", create_sidebar ~visible:false ~title:"Hidden" ());
      ( "pending",
        create_sidebar ~title:"Generating title..." ~title_pending:true () );
      ("tokens_only", create_sidebar ~tokens:999 () );
      ("percent_no_tokens", create_sidebar ~percent:80 ~cost:0.5 () );
      ("cost_only", create_sidebar ~cost:0.01 () );
      ("limit_danger",
       create_sidebar ~limit_left:0. ~limit_danger:true () );
      ("limit_negative", create_sidebar ~limit_left:(-2.5) () );
      ("mcp_two",
       create_sidebar
         ~mcp:
           [
             { name = "one"; status = Connected };
             { name = "two"; status = Failed };
           ]
         ());
      ("mcp_closed", create_sidebar ~mcp:mcp_fixture ~mcp_open:false () );
      ("mcp_closed_clean",
       create_sidebar
         ~mcp:
           [
             { name = "a"; status = Connected };
             { name = "b"; status = Connected };
             { name = "c"; status = Disabled };
           ]
         ~mcp_open:false ());
      ("todo_closed", create_sidebar ~todos:todo_fixture ~todo_open:false () );
      ("todo_two",
       create_sidebar
         ~todos:
           [
             { content = "one"; status = Pending };
             { content = "two"; status = Completed };
           ]
         ~todo_open:false ());
      ("onboarding", create_sidebar ~onboarding:true () );
      ( "onboarding_dir",
        create_sidebar ~onboarding:true ~directory:"~/proj:feature/x" () );
      ( "long_dir",
        create_sidebar
          ~directory:
            "/very/long/path/to/some/project/directory/name:branch-name"
          ());
      ("empty_title", create_sidebar ~title:"" ());
      ("unicode_title",
       create_sidebar ~title:"世界你好世界你好世界你好世界你好世界" () );
      ("nocolor", create_sidebar ~color_enabled:false ~tokens:100 ~cost:1. () );
      ( "light",
        create_sidebar ~theme:Tui_theme.opencode_light ~tokens:100
          ~mcp:mcp_fixture ~todos:todo_fixture ~onboarding:true
          ~directory:"/tmp/x" () );
    ]
  in
  List.iter
    (fun (name, s) ->
      List.iter
        (fun width ->
          out_lines
            (Printf.sprintf "section.%s.content.%d" name width)
            (content_rows ~width s);
          out_lines
            (Printf.sprintf "section.%s.context.%d" name width)
            (context_section ~width s);
          out_lines
            (Printf.sprintf "section.%s.limit.%d" name width)
            (limit_section ~width s);
          out_lines
            (Printf.sprintf "section.%s.mcp.%d" name width)
            (mcp_section ~width s);
          out_lines
            (Printf.sprintf "section.%s.todo.%d" name width)
            (todo_section ~width s))
        [ 10; 20; 42; 72 ];
      List.iter
        (fun (width, height) ->
          out_lines
            (Printf.sprintf "render.%s.%dx%d" name width height)
            (render_sidebar ~width ~height s);
          out_lines
            (Printf.sprintf "render.%s.nocolor.%dx%d" name width height)
            (render_sidebar ~color:false ~width ~height s);
          out_lines
            (Printf.sprintf "onboarding.%s.%dx%d" name width height)
            (onboarding_lines ~width ~height s))
        [ (42, 24); (42, 10); (42, 40); (20, 24); (72, 30); (10, 5);
          (42, 21); (42, 22); (10, 3); (11, 4) ])
    variants;
  (* default width render *)
  out_lines "render.default_width" (render_sidebar ~height:12 (rich_sidebar ()));
  (* scroll behaviour *)
  let s = { (rich_sidebar ()) with scroll = 0 } in
  List.iter
    (fun body_height ->
      List.iter
        (fun scroll ->
          out_i
            (Printf.sprintf "clamp_scroll.%d.%d" body_height scroll)
            (clamp_sidebar_scroll ~body_height { s with scroll }))
        [ -5; 0; 1; 5; 20; 100 ];
      List.iter
        (fun delta ->
          let moved = scroll_sidebar ~body_height ~delta s in
          out_i
            (Printf.sprintf "scroll_sidebar.%d.%d" body_height delta)
            moved.scroll)
        [ -3; -1; 1; 4; 50 ])
    [ 0; 1; 5; 10; 30; 100 ];
  List.iter
    (fun scroll ->
      out_lines
        (Printf.sprintf "render.scrolled.%d" scroll)
        (render_sidebar ~width:42 ~height:16 { s with scroll }))
    [ 0; 1; 3; 7; 100; -2 ];
  (* toggles *)
  let two_mcp =
    create_sidebar
      ~mcp:
        [ { name = "a"; status = Connected }; { name = "b"; status = Failed } ]
      ()
  in
  out_b "toggle_mcp.two" (toggle_mcp two_mcp).mcp_open;
  out_b "toggle_mcp.rich" (toggle_mcp (rich_sidebar ())).mcp_open;
  out_b "toggle_mcp.rich_twice"
    (toggle_mcp (toggle_mcp (rich_sidebar ()))).mcp_open;
  out_b "toggle_todo.rich" (toggle_todo (rich_sidebar ())).todo_open;
  let two_todo =
    create_sidebar
      ~todos:
        [ { content = "a"; status = Pending };
          { content = "b"; status = Pending } ]
      ()
  in
  out_b "toggle_todo.two" (toggle_todo two_todo).todo_open;
  (* hit testing grid *)
  let hit_sidebar = { (rich_sidebar ()) with onboarding = false } in
  List.iter
    (fun (width, height, scroll) ->
      let s = { hit_sidebar with scroll } in
      for y = -1 to height do
        List.iter
          (fun x ->
            out
              (Printf.sprintf "hit.%dx%d.s%d.%d.%d" width height scroll x y)
              (hit_s (sidebar_hit ~width ~height s ~x ~y)))
          [ -1; 0; 5; 41; width ]
      done)
    [ (42, 24, 0); (42, 16, 3); (42, 40, 0); (20, 24, 0) ];
  out "hit.hidden"
    (hit_s
       (sidebar_hit ~width:42 ~height:24
          (create_sidebar ~visible:false ()) ~x:5 ~y:5));
  let onboarding_hit = rich_sidebar () in
  for y = 0 to 29 do
    out
      (Printf.sprintf "hit.onboarding.%d" y)
      (hit_s (sidebar_hit ~width:42 ~height:30 onboarding_hit ~x:5 ~y))
  done;
  (* drop_last_cell *)
  List.iteri
    (fun i line -> out (Printf.sprintf "drop.%d" i) (drop_last_cell line))
    [
      "";
      "a";
      "abc";
      "\027[38;2;1;2;3mhello\027[0m";
      "\027[1mab\027[0m";
      "世界";
      "a世b";
      "\027[48;2;9;9;9m  \027[0m";
      "no ansi at all ";
    ]

let tab_fixture () =
  [
    make_tab ~title:"First session" ~detail:"proj ⎇ main" "s1";
    make_tab ~title:"Second" ~detail:"proj" ~unread:Activity "s2";
    make_tab ~detail:"other" ~unread:Error_unread ~busy:true "s3";
    make_tab ~title:"A very long session title that overflows" ~detail:"x"
      ~attention:Attention_permission "s4";
    make_tab ~title:"Question" ~attention:Attention_question ~busy:true "s5";
    make_tab ~draft:true "draft";
  ]

let many_tabs n =
  List.init n (fun i ->
      make_tab
        ~title:(Printf.sprintf "Session number %d" (i + 1))
        ~detail:"proj"
        (Printf.sprintf "t%d" (i + 1)))

let section_tabs_model () =
  out "const.new_session_title" new_session_tab_title;
  out_lines "spinner_frames" tab_spinner_frames;
  let marker_tabs =
    [
      make_tab "plain";
      make_tab ~draft:true "draft";
      make_tab ~unread:Activity "act";
      make_tab ~unread:Error_unread "err";
      make_tab ~busy:true "busy";
      make_tab ~busy:true ~unread:Error_unread "busy_err";
      make_tab ~attention:Attention_permission ~busy:true "perm";
      make_tab ~attention:Attention_question ~unread:Activity "ques";
    ]
  in
  List.iter
    (fun tab ->
      List.iter
        (fun frame ->
          out
            (Printf.sprintf "marker.%s.%d" tab.session_id frame)
            (tab_marker ~frame tab))
        [ -11; -1; 0; 1; 9; 10; 25 ];
      out ("marker.default." ^ tab.session_id) (tab_marker tab);
      out ("tab_title." ^ tab.session_id) (tab_title tab))
    marker_tabs;
  out "tab_title.titled" (tab_title (make_tab ~title:"Hi" "x"));
  (* dedupe *)
  out_tabs "dedupe.none" (dedupe_tabs (tab_fixture ()));
  out_tabs "dedupe.dups"
    (dedupe_tabs
       [
         make_tab ~title:"A" "s1";
         make_tab ~title:"B" "s2";
         make_tab ~title:"A2" "s1";
         make_tab "s3";
         make_tab ~title:"B2" "s2";
       ]);
  out_tabs "dedupe.empty" (dedupe_tabs []);
  (* tab_detail *)
  List.iter
    (fun (project, current, default_branch, worktree) ->
      out
        (Printf.sprintf "detail.%s.%s.%s.%b" project
           (Option.value current ~default:"-")
           (Option.value default_branch ~default:"-")
           worktree)
        (tab_detail ~project ~current ~default_branch ~worktree))
    [
      ("proj", Some "main", Some "main", true);
      ("proj", Some "feature", Some "main", true);
      ("proj", Some "feature", Some "main", false);
      ("", Some "feature", Some "main", true);
      ("proj", None, Some "main", true);
      ("proj", Some "feature", None, true);
      ("proj", None, None, true);
      ("", None, None, false);
      ("proj", Some "main", Some "main", false);
    ];
  (* open_tab *)
  let base = many_tabs 3 in
  out_tabs "open.new" (open_tab base (make_tab ~title:"New" "t9"));
  out_tabs "open.existing_title"
    (open_tab base (make_tab ~title:"Renamed" "t2"));
  out_tabs "open.existing_notitle" (open_tab base (make_tab "t2"));
  out_tabs "open.empty" (open_tab [] (make_tab "only"));
  (* close_tab *)
  List.iter
    (fun id ->
      let tabs, next = close_tab base id in
      out_tabs ("close." ^ id) tabs;
      out ("close.next." ^ id) (Option.value next ~default:"-"))
    [ "t1"; "t2"; "t3"; "missing" ];
  let tabs, next = close_tab [ make_tab "only" ] "only" in
  out_tabs "close.only" tabs;
  out "close.only.next" (Option.value next ~default:"-");
  (* record_closed / reopen *)
  let stack = [] in
  let stack = record_closed stack (make_tab ~title:"A" "a") 0 in
  let stack = record_closed stack (make_tab ~title:"B" "b") 1 in
  let stack = record_closed stack (make_tab ~title:"A2" "a") 2 in
  out_closed "record_closed" stack;
  let big_stack =
    List.fold_left
      (fun acc i ->
        record_closed acc
          (make_tab (Printf.sprintf "c%d" i))
          i)
      [] (List.init 30 (fun i -> i))
  in
  out_closed "record_closed.limit" big_stack;
  let reopen_cases =
    [
      ("basic", stack, many_tabs 2);
      ("empty_stack", [], many_tabs 2);
      ("all_open", stack, [ make_tab "a"; make_tab "b" ]);
      ("newest_open", stack, [ make_tab "a" ]);
      ("insert_clamp", [ { tab = make_tab "z"; index = 99 } ], many_tabs 2);
      ("insert_mid", [ { tab = make_tab "z"; index = 1 } ], many_tabs 3);
    ]
  in
  List.iter
    (fun (name, stack, tabs) ->
      let closed, next, id = reopen_tab stack tabs in
      out_closed ("reopen." ^ name ^ ".closed") closed;
      (match next with
       | Some tabs -> out_tabs ("reopen." ^ name ^ ".tabs") tabs
       | None -> out ("reopen." ^ name ^ ".tabs") "-");
      out ("reopen." ^ name ^ ".id") (Option.value id ~default:"-");
      List.iter
        (fun wanted ->
          let closed, next, id = reopen_tab_by_id stack tabs wanted in
          out_closed
            (Printf.sprintf "reopen_by_id.%s.%s.closed" name wanted)
            closed;
          (match next with
           | Some tabs ->
               out_tabs
                 (Printf.sprintf "reopen_by_id.%s.%s.tabs" name wanted)
                 tabs
           | None ->
               out (Printf.sprintf "reopen_by_id.%s.%s.tabs" name wanted) "-");
          out
            (Printf.sprintf "reopen_by_id.%s.%s.id" name wanted)
            (Option.value id ~default:"-"))
        [ "a"; "b"; "z"; "missing" ])
    reopen_cases;
  (* move_tab *)
  List.iter
    (fun (id, index) ->
      out_tabs
        (Printf.sprintf "move.%s.%d" id index)
        (move_tab (many_tabs 5) id index))
    [ ("t1", 0); ("t1", 4); ("t5", 0); ("t3", 1); ("t3", 3); ("t2", -5);
      ("t2", 99); ("missing", 2) ];
  (* cycle_tab *)
  let cycle_tabs =
    [
      make_tab "a";
      make_tab ~unread:Activity "b";
      make_tab "c";
      make_tab ~unread:Error_unread "d";
    ]
  in
  List.iter
    (fun active ->
      List.iter
        (fun direction ->
          let found = cycle_tab cycle_tabs active direction in
          out
            (Printf.sprintf "cycle.%s.%d" active direction)
            (match found with Some t -> t.session_id | None -> "-");
          let found =
            cycle_tab
              ~matches:(fun t -> t.unread <> None)
              cycle_tabs active direction
          in
          out
            (Printf.sprintf "cycle_unread.%s.%d" active direction)
            (match found with Some t -> t.session_id | None -> "-"))
        [ 1; -1; 2; 0 ])
    [ "a"; "b"; "d"; "missing"; "" ];
  out "cycle.empty"
    (match cycle_tab [] "a" 1 with Some t -> t.session_id | None -> "-");
  out "cycle.single"
    (match cycle_tab [ make_tab "a" ] "a" 1 with
     | Some t -> t.session_id
     | None -> "-");
  (* history *)
  let h = empty_history in
  out_history "history.empty" h;
  let h = record_history h "a" in
  let h = record_history h "b" in
  let h = record_history h "b" in
  let h = record_history h "c" in
  out_history "history.abc" h;
  let h_back, id = move_history h (many_tabs 3) (-1) in
  out_history "history.back_no_tabs" h_back;
  out "history.back_no_tabs.id" (Option.value id ~default:"-");
  let tabs_abc = [ make_tab "a"; make_tab "b"; make_tab "c" ] in
  let h1, id1 = move_history h tabs_abc (-1) in
  out_history "history.back1" h1;
  out "history.back1.id" (Option.value id1 ~default:"-");
  let h2, id2 = move_history h1 tabs_abc (-1) in
  out_history "history.back2" h2;
  out "history.back2.id" (Option.value id2 ~default:"-");
  let h3, id3 = move_history h2 tabs_abc (-1) in
  out_history "history.back3" h3;
  out "history.back3.id" (Option.value id3 ~default:"-");
  let h4, id4 = move_history h2 tabs_abc 1 in
  out_history "history.forward" h4;
  out "history.forward.id" (Option.value id4 ~default:"-");
  let h_branch = record_history h1 "z" in
  out_history "history.branch" h_branch;
  let h_big =
    List.fold_left
      (fun acc i -> record_history acc (Printf.sprintf "h%d" i))
      empty_history (List.init 105 (fun i -> i))
  in
  out_history "history.limit" h_big;
  (* pin / rotate *)
  List.iter
    (fun active ->
      out_tabs ("pin." ^ active) (pin_active (many_tabs 4) active);
      out_tabs ("rotate." ^ active) (rotate_to_front (many_tabs 4) active))
    [ "t1"; "t2"; "t4"; "missing" ];
  out_tabs "pin.dups"
    (pin_active [ make_tab "a"; make_tab "b"; make_tab "a" ] "b");
  out_tabs "rotate.dups"
    (rotate_to_front [ make_tab "a"; make_tab "b"; make_tab "a" ] "b");
  (* state steps *)
  let state = create_tabs (tab_fixture ()) "s1" in
  out_state "state.initial" state;
  let keys =
    [
      ("ctrl_tab", Ctrl_tab);
      ("alt_down", Alt_down);
      ("ctrl_shift_tab", Ctrl_shift_tab);
      ("alt_up", Alt_up);
      ("alt_shift_down", Alt_shift_down);
      ("alt_shift_up", Alt_shift_up);
      ("leader_1", Leader_digit 1);
      ("leader_3", Leader_digit 3);
      ("leader_10", Leader_digit 10);
      ("leader_0", Leader_digit 0);
      ("leader_neg", Leader_digit (-2));
      ("leader_w", Leader_w);
      ("ctrl_shift_t", Ctrl_shift_t);
      ("ctrl_i", Ctrl_i);
      ("leader_b", Leader_b);
      ("escape", Escape);
      ("ctrl_c", Ctrl_c);
      ("other", Other_key);
    ]
  in
  List.iter
    (fun (name, key) -> out_action ("step." ^ name) (step_tabs state key))
    keys;
  (* a scripted sequence *)
  let sequence =
    [
      Ctrl_tab; Ctrl_tab; Ctrl_tab; Ctrl_shift_tab; Alt_shift_down;
      Leader_digit 2; Leader_w; Ctrl_shift_t; Ctrl_tab; Leader_w;
      Leader_w; Ctrl_i; Ctrl_shift_t; Ctrl_shift_t;
    ]
  in
  let _ =
    List.fold_left
      (fun state (i, key) ->
        let next, action = step_tabs state key in
        out_action (Printf.sprintf "sequence.%d" i) (next, action);
        next)
      state
      (List.mapi (fun i key -> (i, key)) sequence)
  in
  (* close everything then reopen *)
  let small = create_tabs (many_tabs 2) "t1" in
  let small, _ = step_tabs small Leader_w in
  out_state "drain.1" small;
  let small, _ = step_tabs small Leader_w in
  out_state "drain.2" small;
  let small, action = step_tabs small Leader_w in
  out_action "drain.3" (small, action);
  let small, action = step_tabs small Ctrl_tab in
  out_action "drain.cycle_empty" (small, action);
  let small, action = step_tabs small Ctrl_shift_t in
  out_action "drain.reopen" (small, action);
  (* close_tab_by_id *)
  List.iter
    (fun id ->
      out_action ("close_by_id." ^ id) (close_tab_by_id state id))
    [ "s1"; "s3"; "draft"; "missing" ];
  (* activate variants *)
  List.iter
    (fun id ->
      out_action ("activate." ^ id) (activate state id);
      out_action ("activate_cyclic." ^ id) (activate_cyclic state id))
    [ "s1"; "s4"; "missing" ];
  (* history forward through step_tabs after activations *)
  let hstate = create_tabs tabs_abc "a" in
  let hstate, _ = activate hstate "b" in
  let hstate, _ = activate hstate "c" in
  let hstate = { hstate with history = { hstate.history with index = 0 } } in
  out_action "step.ctrl_i.forward" (step_tabs hstate Ctrl_i);
  let hstate2, _ = step_tabs hstate Ctrl_i in
  out_action "step.ctrl_i.forward2" (step_tabs hstate2 Ctrl_i)

let section_rails () =
  let state = create_tabs (tab_fixture ()) "s2" in
  List.iter
    (fun (width, height) ->
      out_lines
        (Printf.sprintf "rail.%dx%d" width height)
        (render_tabs ~width ~height state);
      out_lines
        (Printf.sprintf "rail.hovered.%dx%d" width height)
        (render_tabs ~hovered:"s4" ~frame:3 ~width ~height state);
      out_lines
        (Printf.sprintf "rail.nocolor.%dx%d" width height)
        (render_tabs ~color:false ~width ~height state))
    [ (42, 20); (42, 8); (20, 16); (12, 16); (11, 16); (5, 16); (4, 10);
      (1, 5); (72, 20) ];
  out_lines "rail.default_width" (render_tabs ~height:10 state);
  let empty_state = create_tabs [] "" in
  out_lines "rail.empty" (render_tabs ~width:42 ~height:6 empty_state);
  out_lines "rail.empty_compact"
    (render_tabs ~width:5 ~height:6 empty_state);
  let many_state = create_tabs (many_tabs 12) "t7" in
  out_lines "rail.many" (render_tabs ~width:42 ~height:30 many_state);
  out_lines "rail.many_hovered"
    (render_tabs ~hovered:"t12" ~width:30 ~height:30 many_state);
  let light_state =
    { state with theme = Tui_theme.opencode_light; color_enabled = false }
  in
  out_lines "rail.light_nocolor"
    (render_tabs ~width:42 ~height:16 light_state);
  out_lines "rail.light_color_override"
    (render_tabs ~color:true ~width:42 ~height:16 light_state);
  (* marquee *)
  List.iter
    (fun title ->
      List.iter
        (fun width ->
          out_b
            (Printf.sprintf "marquee_overflows.%s.%d" title width)
            (marquee_overflows title width);
          List.iter
            (fun offset ->
              out
                (Printf.sprintf "marquee.%s.%d.%d" title width offset)
                (marquee_text title width offset))
            [ -2; 0; 1; 3; 7; 20; 100 ])
        [ 0; 1; 5; 10; 20 ])
    [ "short"; "a very long session title here"; "世界世界世界世界";
      "exactwidth" ];
  out_i "marquee_cycle.short" (marquee_cycle_width "short");
  out_i "marquee_cycle.wide" (marquee_cycle_width "世界");
  out "marquee_gap" marquee_gap;
  (* horizontal layout grid *)
  List.iter
    (fun count ->
      List.iter
        (fun active_at ->
          let tabs = many_tabs count in
          let active =
            if count = 0 then ""
            else (List.nth tabs (min active_at (count - 1))).session_id
          in
          let state = create_tabs tabs active in
          List.iter
            (fun width ->
              let layout = horizontal_layout ~width state in
              out
                (Printf.sprintf "hlayout.%d.%d.%d" count active_at width)
                (Printf.sprintf "%d,%d,%d,%d,%d,%d" layout.hl_start
                   layout.hl_count layout.hl_cell_width
                   layout.hl_before_width layout.hl_after layout.hl_markers);
              for x = -2 to width + 2 do
                let at = tab_at_horizontal ~width state x in
                out
                  (Printf.sprintf "tab_at_h.%d.%d.%d.%d" count active_at
                     width x)
                  (match at with
                   | Some (index, tab, close_x) ->
                       Printf.sprintf "%d:%s:%d" index tab.session_id close_x
                   | None -> "-");
                out_b
                  (Printf.sprintf "add_at_h.%d.%d.%d.%d" count active_at
                     width x)
                  (add_at_horizontal ~width state x)
              done)
            [ 10; 30; 60; 120 ])
        [ 0; 2; 9 ])
    [ 0; 1; 3; 8; 15 ];
  (* vertical hit test *)
  List.iter
    (fun width ->
      for y = -1 to 16 do
        let at = tab_at_vertical ~width state y in
        out
          (Printf.sprintf "tab_at_v.%d.%d" width y)
          (match at with
           | Some (index, tab) ->
               Printf.sprintf "%d:%s" index tab.session_id
           | None -> "-")
      done)
    [ 42; 12; 11; 5 ];
  (* horizontal render *)
  List.iter
    (fun (name, state) ->
      List.iter
        (fun width ->
          out
            (Printf.sprintf "hrail.%s.%d" name width)
            (render_tabs_horizontal ~width state);
          out
            (Printf.sprintf "hrail.%s.hovered.%d" name width)
            (render_tabs_horizontal ~hovered:"s4" ~frame:2
               ~marquee_offset:5 ~width state);
          out
            (Printf.sprintf "hrail.%s.nocolor.%d" name width)
            (render_tabs_horizontal ~color:false ~width state);
          List.iter
            (fun hovered ->
              out_b
                (Printf.sprintf "hover_marquee.%s.%d.%s" name width
                   (Option.value hovered ~default:"-"))
                (hover_marquee_active ~width state hovered))
            [ None; Some "s1"; Some "s4"; Some "missing" ])
        [ 10; 30; 60; 120; 200 ])
    [
      ("fixture", state);
      ("empty", empty_state);
      ("many", many_state);
      ("one", create_tabs [ make_tab ~title:"Only" "only" ] "only");
      ("draft_only", create_tabs [ make_tab ~draft:true "draft" ] "draft");
    ];
  List.iter
    (fun offset ->
      out
        (Printf.sprintf "hrail.marquee_offset.%d" offset)
        (render_tabs_horizontal ~hovered:"s4" ~marquee_offset:offset
           ~width:60 state))
    [ 0; 1; 4; 9; 30; -3 ];
  (* step_sidebar *)
  let sidebar = create_sidebar () in
  let hidden = create_sidebar ~visible:false () in
  List.iter
    (fun (name, s) ->
      List.iter
        (fun (total_width, tabs_width) ->
          List.iter
            (fun (key_name, key) ->
              let next = step_sidebar ~total_width ~tabs_width s key in
              out_b
                (Printf.sprintf "step_sidebar.%s.%d.%d.%s" name total_width
                   tabs_width key_name)
                next.visible)
            [
              ("leader_b", Leader_b);
              ("escape", Escape);
              ("ctrl_c", Ctrl_c);
              ("ctrl_tab", Ctrl_tab);
              ("other", Other_key);
            ])
        [ (200, 42); (162, 42); (161, 42); (100, 0); (120, 0); (121, 0) ])
    [ ("visible", sidebar); ("hidden", hidden) ]

let section_storage () =
  ignore (Sys.command ("rm -rf " ^ root));
  ignore (Sys.command ("mkdir -p " ^ root ^ "/state"));
  out "path.tabs_default" (tabs_file_path ());
  out "path.onboarding_default" (onboarding_file_path ());
  out "path.view_mcp" (sidebar_view_path "opencode.sidebar.mcp");
  out "path.view_custom" (sidebar_view_path "custom.plugin");
  (* load from missing file *)
  out_tabs "storage.load_missing"
    (load_stored_tabs ~path:(root ^ "/nope/tabs.json") ~directory:"/proj" ());
  out_b "storage.onboarding_missing"
    (onboarding_dismissed ~path:(root ^ "/nope.json") ());
  out_b "storage.mcp_open_missing"
    (load_mcp_open ~path:(root ^ "/nope.json") ());
  out_b "storage.todo_open_missing"
    (load_todo_open ~path:(root ^ "/nope.json") ());
  (* save + load roundtrips, both scopes *)
  let path = root ^ "/tabs.json" in
  let tabs =
    [
      make_tab ~title:"Alpha" "a";
      make_tab "b";
      make_tab ~draft:true "draft";
      make_tab ~title:"Alpha dup" "a";
    ]
  in
  save_stored_tabs ~path ~directory:"/proj" tabs;
  out_file "storage.saved_cwd" path;
  out_tabs "storage.load_cwd"
    (load_stored_tabs ~path ~directory:"/proj" ());
  out_tabs "storage.load_other_dir"
    (load_stored_tabs ~path ~directory:"/other" ());
  out_tabs "storage.load_global_empty"
    (load_stored_tabs ~path ~scope:"global" ~directory:"/proj" ());
  save_stored_tabs ~path ~scope:"global" ~directory:"/proj"
    [ make_tab ~title:"Global one" "g1" ];
  out_file "storage.saved_global" path;
  out_tabs "storage.load_global"
    (load_stored_tabs ~path ~scope:"global" ~directory:"/proj" ());
  out_tabs "storage.load_cwd_after_global"
    (load_stored_tabs ~path ~directory:"/proj" ());
  save_stored_tabs ~path ~directory:"/second" [ make_tab "s" ];
  out_file "storage.saved_second_dir" path;
  out_tabs "storage.load_second"
    (load_stored_tabs ~path ~directory:"/second" ());
  save_stored_tabs ~path ~directory:"/proj" [ make_tab ~title:"New" "n" ];
  out_file "storage.saved_replace_dir" path;
  (* nested path creation + atomic tmp cleanup *)
  let nested = root ^ "/deep/nested/dir/tabs.json" in
  save_stored_tabs ~path:nested ~directory:"/proj" [ make_tab "x" ];
  out_file "storage.saved_nested" nested;
  out_b "storage.tmp_gone" (Sys.file_exists (nested ^ ".tmp"));
  (* default path save/load through TSB_STATE *)
  save_stored_tabs ~directory:"/proj" [ make_tab ~title:"Default" "d1" ];
  out_file "storage.saved_default" (tabs_file_path ());
  out_tabs "storage.load_default" (load_stored_tabs ~directory:"/proj" ());
  (* legacy shapes *)
  let legacy_cases =
    [
      ("flat_array",
       "[{\"sessionID\":\"l1\",\"title\":\"Legacy\"},{\"sessionID\":\"l2\"}]");
      ("tabs_key", "{\"tabs\":[{\"sessionID\":\"l3\"}]}");
      ("global_array", "{\"global\":[{\"sessionID\":\"g\"}]}");
      ("global_entry",
       "{\"global\":{\"tabs\":[{\"sessionID\":\"g2\",\"title\":\"G\"}],\"unread\":{}}}");
      ("cwd_entry",
       "{\"cwd\":{\"/proj\":{\"tabs\":[{\"sessionID\":\"c1\"}],\"unread\":{}}}}");
      ("dups",
       "[{\"sessionID\":\"d\",\"title\":\"first\"},{\"sessionID\":\"d\",\"title\":\"second\"}]");
      ("empty_id", "[{\"sessionID\":\"\"},{\"sessionID\":\"ok\"}]");
      ("bad_items",
       "[{\"title\":\"no id\"},{\"sessionID\":42},\"str\",null,{\"sessionID\":\"ok\",\"title\":7}]");
      ("corrupt", "{not json");
      ("empty_file", "");
      ("scalar", "42");
      ("null_doc", "null");
      ("tabs_not_array", "{\"tabs\":{}}");
      ("legacy_beats_cwd",
       "{\"tabs\":[{\"sessionID\":\"legacy\"}],\"cwd\":{\"/proj\":{\"tabs\":[{\"sessionID\":\"cwd\"}]}}}");
      ("empty_legacy_falls_through",
       "{\"tabs\":[],\"cwd\":{\"/proj\":{\"tabs\":[{\"sessionID\":\"cwd\"}]}}}");
    ]
  in
  List.iter
    (fun (name, content) ->
      let path = root ^ "/legacy_" ^ name ^ ".json" in
      write_file path content;
      out_tabs ("storage.legacy." ^ name ^ ".cwd")
        (load_stored_tabs ~path ~directory:"/proj" ());
      out_tabs ("storage.legacy." ^ name ^ ".global")
        (load_stored_tabs ~path ~scope:"global" ~directory:"/proj" ());
      (* saving over a legacy/corrupt file *)
      save_stored_tabs ~path ~directory:"/proj" [ make_tab "fresh" ];
      out_file ("storage.legacy." ^ name ^ ".resaved") path)
    legacy_cases;
  (* tabs_of_json / read_tabs_file direct *)
  out_tabs "storage.tabs_of_json.none" (tabs_of_json None);
  out_tabs "storage.tabs_of_json.scalar"
    (tabs_of_json (Some (Json.String "x")));
  (match read_tabs_file (root ^ "/tabs.json") with
   | Some json -> out "storage.read_tabs_file" (Json.to_string json)
   | None -> out "storage.read_tabs_file" "-");
  out "storage.read_tabs_file.missing"
    (match read_tabs_file (root ^ "/missing.json") with
     | Some _ -> "some"
     | None -> "-");
  (* onboarding + view storage *)
  let onboarding_path = root ^ "/getting-started.json" in
  out_b "storage.onboarding_before"
    (onboarding_dismissed ~path:onboarding_path ());
  dismiss_onboarding ~path:onboarding_path ();
  out_file "storage.onboarding_file" onboarding_path;
  out_b "storage.onboarding_after"
    (onboarding_dismissed ~path:onboarding_path ());
  write_file onboarding_path "{\"dismissed\":false}";
  out_b "storage.onboarding_false"
    (onboarding_dismissed ~path:onboarding_path ());
  write_file onboarding_path "garbage";
  out_b "storage.onboarding_corrupt"
    (onboarding_dismissed ~path:onboarding_path ());
  dismiss_onboarding ();
  out_file "storage.onboarding_default_file" (onboarding_file_path ());
  out_b "storage.onboarding_default" (onboarding_dismissed ());
  let view_path = root ^ "/view.json" in
  save_mcp_open ~path:view_path false;
  out_file "storage.view_saved_closed" view_path;
  out_b "storage.mcp_open_closed" (load_mcp_open ~path:view_path ());
  save_todo_open ~path:view_path true;
  out_file "storage.view_saved_open" view_path;
  out_b "storage.todo_open_open" (load_todo_open ~path:view_path ());
  write_file view_path "{\"open\":\"yes\"}";
  out_b "storage.view_wrong_type" (load_sidebar_open ~path:view_path "p");
  write_file view_path "{}";
  out_b "storage.view_empty_obj" (load_sidebar_open ~path:view_path "p");
  save_mcp_open false;
  out_file "storage.view_mcp_default_file"
    (sidebar_view_path "opencode.sidebar.mcp");
  out_b "storage.mcp_open_default" (load_mcp_open ());
  save_todo_open true;
  out_b "storage.todo_open_default" (load_todo_open ());
  (* save into a path whose parent is a file: silently ignored *)
  let blocker = root ^ "/blocker" in
  write_file blocker "x";
  save_stored_tabs ~path:(blocker ^ "/tabs.json") ~directory:"/proj"
    [ make_tab "x" ];
  out_b "storage.blocked_save" (Sys.file_exists (blocker ^ "/tabs.json"));
  dismiss_onboarding ~path:(blocker ^ "/gs.json") ();
  out_b "storage.blocked_dismiss" (Sys.file_exists (blocker ^ "/gs.json"))

let section_composer () =
  List.iter
    (fun id -> out "composer_label" (composer_tab_label id))
    composer_tab_order;
  out "composer_order"
    (String.concat "," (List.map composer_tab_s composer_tab_order));
  List.iter
    (fun (scripts, subagents, shells) ->
      out
        (Printf.sprintf "busy_tab.%d.%d.%d" scripts subagents shells)
        (composer_tab_s (busy_tab ~scripts ~subagents ~shells)))
    [ (0, 0, 0); (1, 0, 0); (0, 1, 0); (0, 0, 1); (2, 3, 4); (0, 0, 5) ];
  let entries =
    [
      (Subagents, [ "agent one"; "agent two" ]);
      (Shell, [ "ls -la"; "make test"; "git status" ]);
      (Scripts, []);
      (Terminals, [ "term 1" ]);
    ]
  in
  let entry_ids =
    [ (Subagents, [ "a1"; "a2" ]); (Shell, [ "s1"; "s2"; "s3" ]) ]
  in
  let variants =
    [
      ("default", create_composer ());
      ("open", create_composer ~open_:true ~entries ~entry_ids () );
      ( "all_tabs",
        create_composer ~open_:true
          ~registered:[ Terminals; Subagents; Scripts; Shell ]
          ~entries ~entry_ids () );
      ( "default_tab",
        create_composer ~open_:true ~registered:[ Shell; Scripts ]
          ~default_tab:Scripts ~entries () );
      ( "default_tab_missing",
        create_composer ~open_:true ~registered:[ Shell ]
          ~default_tab:Terminals ~entries () );
      ("no_tabs", create_composer ~open_:true ~registered:[] () );
      ("dup_registered",
       create_composer ~open_:true
         ~registered:[ Shell; Shell; Subagents ] ~entries () );
      ("nocolor",
       create_composer ~open_:true ~entries ~color_enabled:false () );
      ("light",
       create_composer ~open_:true ~entries
         ~theme:Tui_theme.opencode_light () );
    ]
  in
  List.iter
    (fun (name, c) ->
      out_composer ("composer." ^ name) c;
      out_lines ("composer." ^ name ^ ".entries") (composer_entries c);
      out ("composer." ^ name ^ ".empty_text")
        (composer_empty_text c.active_tab);
      out ("composer." ^ name ^ ".hints")
        (String.concat ","
           (List.map
              (fun (label, shortcut) -> label ^ "=" ^ shortcut)
              (composer_hints c)));
      List.iter
        (fun width ->
          out_lines
            (Printf.sprintf "composer.%s.render.%d" name width)
            (render_composer ~width c);
          out_lines
            (Printf.sprintf "composer.%s.render_nocolor.%d" name width)
            (render_composer ~color:false ~width c))
        [ 20; 42; 80; 10; 1 ])
    variants;
  List.iter
    (fun id -> out "composer_empty_text" (composer_empty_text id))
    composer_tab_order;
  (* hints per tab with/without entries *)
  List.iter
    (fun id ->
      let with_entries =
        create_composer ~open_:true ~registered:[ id ] ~default_tab:id
          ~entries:[ (id, [ "x" ]) ] ()
      in
      let without =
        create_composer ~open_:true ~registered:[ id ] ~default_tab:id ()
      in
      out ("hints.with." ^ composer_tab_s id)
        (String.concat ","
           (List.map
              (fun (label, shortcut) -> label ^ "=" ^ shortcut)
              (composer_hints with_entries)));
      out ("hints.without." ^ composer_tab_s id)
        (String.concat ","
           (List.map
              (fun (label, shortcut) -> label ^ "=" ^ shortcut)
              (composer_hints without))))
    composer_tab_order;
  (* key steps *)
  let keys =
    [
      ("left", Left);
      ("right", Right);
      ("up", Up);
      ("down", Down);
      ("return", Return);
      ("ctrl_d", Ctrl_d);
      ("escape", Composer_escape);
      ("ctrl_c", Composer_ctrl_c);
      ("other", Other_composer_key);
    ]
  in
  let base =
    create_composer ~open_:true
      ~registered:[ Subagents; Shell; Scripts; Terminals ]
      ~entries ~entry_ids ()
  in
  List.iter
    (fun (name, key) ->
      let next, action = step_composer base key in
      out ("composer_step." ^ name ^ ".action") (composer_action_s action);
      out_composer ("composer_step." ^ name) next)
    keys;
  let closed = create_composer ~entries () in
  List.iter
    (fun (name, key) ->
      let next, action = step_composer closed key in
      out ("composer_step_closed." ^ name ^ ".action")
        (composer_action_s action);
      out_composer ("composer_step_closed." ^ name) next)
    keys;
  (* sequence: switch, move selection, select, interrupt, close *)
  let sequence =
    [ Right; Down; Down; Down; Up; Return; Ctrl_d; Right; Return; Left;
      Left; Left; Composer_escape; Right ]
  in
    let _ =
    List.fold_left
      (fun c (i, key) ->
        let next, action = step_composer c key in
        out (Printf.sprintf "composer_sequence.%d.action" i)
          (composer_action_s action);
        out_composer (Printf.sprintf "composer_sequence.%d" i) next;
        out_lines
          (Printf.sprintf "composer_sequence.%d.render" i)
          (render_composer ~width:50 next);
        next)
      base
      (List.mapi (fun i key -> (i, key)) sequence)
  in
  (* selected beyond entries after switch *)
  let shell_selected = { base with active_tab = Shell; selected = 2 } in
  let next, action = step_composer shell_selected Return in
  out "composer_select_shell.action" (composer_action_s action);
  out_composer "composer_select_shell" next


(* AE10 harness expansion: edge coverage on top of AE8. *)
let section_ae10 () =
  List.iter
    (fun (name, amount) -> out ("ae10.money." ^ name) (money amount))
    [
      ("inf", infinity); ("neg_inf", neg_infinity); ("nan", nan);
      ("neg_zero", -0.); ("1e15", 1e15); ("neg_1e15", -1e15);
      ("123456789.123", 123456789.123); ("neg_0.004", -0.004);
      ("2.675", 2.675); ("neg_2.675", -2.675);
      ("4.7e16", 4.7e16); ("1e17", 1e17); ("neg_1e17", -1e17);
    ];
  List.iter
    (fun n -> out (Printf.sprintf "ae10.group.%d" n) (group_thousands n))
    [ 4611686018427387903; -4611686018427387904; 1000000000000;
      -1000000000000; 999999999999; 1000000000001; -999; 100 ];
  (* text samples: combining, ZWJ, RTL, ANSI (long segments:
     short ANSI words crash the real wrap/wrap_chars, see
     GAPS AE10-tui_sidebar-1), spaces, CRLF, zero-width;
     widths 2..12 *)
  let samples =
    [
      "café déjà vu naïve façade";
      "á̂̃b ḉd é́́́f";
      "👨‍👩‍👧‍👦 family 👩‍💻 coder 👨‍🚀 astronaut";
      "🏳️‍🌈 flag 👍🏽 thumb 🏴‍☠️ pirate";
      "שלום hello مرحبا world עולם";
      "مرحبا بالعالم هذا نص طويل للاختبار";
      "\027[31mredredredredredredredredredredredred\027[0m plainplainplainplainplainplainplainplain \027[1;32mgreengreengreengreengreengreengreengreen\027[0m endendendendendendendendendend";
      "\027[38;5;196mcolor256color256color256color256color256color256\027[0m \027[48;2;10;20;30mbackgroundbackgroundbackgroundbackgroundbackground\027[0m";
      "\027]8;;http://example.com\007linklinklinklinklinklinklinklink\027]8;;\007 texttexttexttexttexttexttexttext herehereherehereherehereherehere";
      "            ";
      "     a     b     c     ";
      "line one\r\nline two is here\r\n\r\nfourth line";
      "one\rtwo\rthree four five";
      "a​b‌c‍d﻿e f⁠g h";
      "hello​world foo​bar baz qux";
      "世界 é 世界 é 世界 é";
      "\t  indented\ttext  \t end here";
      "a b c d e f g h";
      "keycap 1️⃣ 2️⃣ #️⃣ done";
      "🇺🇸 flag 🇯🇵 flag text";
    ]
  in
  List.iteri
    (fun i s ->
      out_i (Printf.sprintf "ae10.text_width.%d" i) (text_width s);
      for width = 2 to 12 do
        out_lines (Printf.sprintf "ae10.wrap.%d.%d" i width) (wrap width s);
        out_lines
          (Printf.sprintf "ae10.wrap_chars.%d.%d" i width)
          (wrap_chars width s);
        out (Printf.sprintf "ae10.truncate.%d.%d" i width) (truncate width s);
        out (Printf.sprintf "ae10.pad.%d.%d" i width) (pad width s)
      done)
    samples;
  List.iter
    (fun (name, s) ->
      List.iter
        (fun width ->
          out_lines
            (Printf.sprintf "ae10.sidebar.%s.context.%d" name width)
            (context_section ~width s);
          out_lines
            (Printf.sprintf "ae10.sidebar.%s.limit.%d" name width)
            (limit_section ~width s))
        [ 20; 42; 72 ])
    [
      ( "extreme",
        create_sidebar ~title:"Extreme" ~tokens:4611686018427387903
          ~percent:10000 ~cost:infinity ~limit_left:nan () );
      ( "extreme2",
        create_sidebar ~tokens:(-4611686018427387904) ~percent:(-5)
          ~cost:1e15 ~limit_left:neg_infinity ~limit_danger:true () );
      ( "nan_cost",
        create_sidebar ~cost:nan ~limit_left:1e15 () );
    ];
  let tabs50 = many_tabs 50 in
  let tabs50_unread =
    List.mapi
      (fun i t -> if i mod 7 = 3 then { t with unread = Some Activity } else t)
      tabs50
  in
  out_tabs "ae10.tabs50.dedupe"
    (dedupe_tabs
       (tabs50
       @ List.map (fun t -> { t with title = Some "dup" }) (many_tabs 25)));
  List.iter
    (fun (id, index) ->
      out_tabs
        (Printf.sprintf "ae10.tabs50.move.%s.%d" id index)
        (move_tab tabs50 id index))
    [ ("t1", 49); ("t50", 0); ("t25", 25); ("t25", -10); ("t25", 1000);
      ("missing", 10) ];
  List.iter
    (fun (tabs, label) ->
      List.iter
        (fun active ->
          List.iter
            (fun direction ->
              let found = cycle_tab tabs active direction in
              out
                (Printf.sprintf "ae10.tabs50.cycle.%s.%s.%d" label active
                   direction)
                (match found with Some t -> t.session_id | None -> "-");
              let found =
                cycle_tab ~matches:(fun t -> t.unread <> None) tabs active
                  direction
              in
              out
                (Printf.sprintf "ae10.tabs50.cycle_unread.%s.%s.%d" label
                   active direction)
                (match found with Some t -> t.session_id | None -> "-"))
            [ 1; -1; 0; 7; -7; 50; 51 ])
        [ "t1"; "t25"; "t50"; "missing"; "" ])
    [ (tabs50, "plain"); (tabs50_unread, "unread") ];
  out_tabs "ae10.tabs50.open_new"
    (open_tab tabs50 (make_tab ~title:"New" "t51"));
  out_tabs "ae10.tabs50.open_existing"
    (open_tab tabs50 (make_tab ~title:"Renamed" "t25"));
  List.iter
    (fun id ->
      let tabs, next = close_tab tabs50 id in
      out_tabs ("ae10.tabs50.close." ^ id) tabs;
      out ("ae10.tabs50.close_next." ^ id) (Option.value next ~default:"-"))
    [ "t1"; "t25"; "t50"; "missing" ];
  out_tabs "ae10.tabs50.pin_t25" (pin_active tabs50 "t25");
  out_tabs "ae10.tabs50.rotate_t50" (rotate_to_front tabs50 "t50");
  out_tabs "ae10.tabs50.pin_missing" (pin_active tabs50 "missing");
  let closed60 =
    List.fold_left
      (fun acc i -> record_closed acc (make_tab (Printf.sprintf "c%d" i)) i)
      [] (List.init 60 (fun i -> i))
  in
  out_closed "ae10.closed60" closed60;
  let closed60 = record_closed closed60 (make_tab ~title:"again" "c59") 5 in
  out_closed "ae10.closed60.dup_newest" closed60;
  let closed60 = record_closed closed60 (make_tab "c60") 60 in
  out_closed "ae10.closed60.plus_one" closed60;
  let closed, next, id = reopen_tab closed60 tabs50 in
  out_closed "ae10.closed60.reopen.closed" closed;
  (match next with
   | Some tabs -> out_tabs "ae10.closed60.reopen.tabs" tabs
   | None -> out "ae10.closed60.reopen.tabs" "-");
  out "ae10.closed60.reopen.id" (Option.value id ~default:"-");
  List.iter
    (fun wanted ->
      let closed, next, id = reopen_tab_by_id closed60 tabs50 wanted in
      out_closed ("ae10.closed60.reopen_by_id." ^ wanted ^ ".closed") closed;
      (match next with
       | Some tabs ->
           out_tabs ("ae10.closed60.reopen_by_id." ^ wanted ^ ".tabs") tabs
       | None -> out ("ae10.closed60.reopen_by_id." ^ wanted ^ ".tabs") "-");
      out ("ae10.closed60.reopen_by_id." ^ wanted ^ ".id")
        (Option.value id ~default:"-"))
    [ "c35"; "c36"; "c60"; "t1"; "missing" ];
  let hist150 =
    List.fold_left
      (fun acc i -> record_history acc (Printf.sprintf "h%d" i))
      empty_history (List.init 150 (fun i -> i))
  in
  out_history "ae10.history150" hist150;
  let subset = List.init 10 (fun i -> make_tab (Printf.sprintf "h%d" (140 + i))) in
  let h1, id1 = move_history hist150 subset (-1) in
  out_history "ae10.history150.back" h1;
  out "ae10.history150.back.id" (Option.value id1 ~default:"-");
  let h2, id2 = move_history h1 subset 1 in
  out_history "ae10.history150.forward" h2;
  out "ae10.history150.forward.id" (Option.value id2 ~default:"-");
  let state50 = create_tabs tabs50_unread "t25" in
  let sequence =
    [ Ctrl_tab; Ctrl_tab; Ctrl_shift_tab; Alt_shift_down; Alt_shift_up;
      Leader_digit 9; Leader_digit 0; Leader_w; Ctrl_shift_t; Ctrl_i ]
  in
  let _ =
    List.fold_left
      (fun state (i, key) ->
        let next, action = step_tabs state key in
        out_action (Printf.sprintf "ae10.tabs50.sequence.%d" i) (next, action);
        next)
      state50
      (List.mapi (fun i key -> (i, key)) sequence)
  in
  List.iter
    (fun (width, height) ->
      out_lines
        (Printf.sprintf "ae10.tabs50.rail.%dx%d" width height)
        (render_tabs ~width ~height state50))
    [ (42, 60); (12, 60); (5, 60) ];
  List.iter
    (fun width ->
      let layout = horizontal_layout ~width state50 in
      out
        (Printf.sprintf "ae10.tabs50.hlayout.%d" width)
        (Printf.sprintf "%d,%d,%d,%d,%d,%d" layout.hl_start layout.hl_count
           layout.hl_cell_width layout.hl_before_width layout.hl_after
           layout.hl_markers);
      out
        (Printf.sprintf "ae10.tabs50.hrail.%d" width)
        (render_tabs_horizontal ~width state50);
      out
        (Printf.sprintf "ae10.tabs50.hrail.hovered.%d" width)
        (render_tabs_horizontal ~hovered:"t50" ~frame:2 ~marquee_offset:7
           ~width state50);
      List.iter
        (fun x ->
          let at = tab_at_horizontal ~width state50 x in
          out
            (Printf.sprintf "ae10.tabs50.tab_at_h.%d.%d" width x)
            (match at with
             | Some (index, tab, close_x) ->
                 Printf.sprintf "%d:%s:%d" index tab.session_id close_x
             | None -> "-");
          out_b
            (Printf.sprintf "ae10.tabs50.add_at_h.%d.%d" width x)
            (add_at_horizontal ~width state50 x))
        [ -1; 0; 1; 7; 15; 29; 30; 59; 60; 119; 120; 199; 200; 500 ])
    [ 30; 60; 120; 200 ];
  let marquee_titles =
    [
      "世界世界世界世界世界世界世界世界世界世界 session title";
      "👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦 family session";
      "cafécafécafécafécafécafécafécafé combining title";
      "مرحبا بالعالم مرحبا بالعالم مرحبا بالعالم ";
      "a very long plain session title that keeps going and going";
    ]
  in
  List.iteri
    (fun i title ->
      out_i (Printf.sprintf "ae10.marquee_cycle.%d" i)
        (marquee_cycle_width title);
      List.iter
        (fun width ->
          out_b
            (Printf.sprintf "ae10.marquee_overflows.%d.%d" i width)
            (marquee_overflows title width);
          for offset = -3 to marquee_cycle_width title + 5 do
            out
              (Printf.sprintf "ae10.marquee.%d.%d.%d" i width offset)
              (marquee_text title width offset)
          done)
        [ 5; 10; 20 ])
    marquee_titles;
  ignore (Sys.command ("mkdir -p " ^ root ^ "/ae10"));
  List.iter
    (fun (name, content) ->
      let path = root ^ "/ae10/tabs_" ^ name ^ ".json" in
      write_file path content;
      out_tabs ("ae10.storage.tabs." ^ name ^ ".cwd")
        (load_stored_tabs ~path ~directory:"/proj" ());
      out_tabs ("ae10.storage.tabs." ^ name ^ ".global")
        (load_stored_tabs ~path ~scope:"global" ~directory:"/proj" ());
      save_stored_tabs ~path ~directory:"/proj" [ make_tab "fresh" ];
      out_file ("ae10.storage.tabs." ^ name ^ ".resaved") path)
    [
      ("number", "12345");
      ("string", "\"hello\"");
      ("bool_true", "true");
      ("bool_false", "false");
      ("empty_obj", "{}");
      ("array_of_arrays", "[[{\"sessionID\":\"x\"}]]");
      ("tabs_null", "{\"tabs\":null}");
      ("tabs_number", "{\"tabs\":42}");
      ("tabs_string", "{\"tabs\":\"nope\"}");
      ("tabs_nested_obj", "{\"tabs\":{\"nested\":[{\"sessionID\":\"x\"}]}}");
      ("global_string", "{\"global\":\"nope\"}");
      ("global_tabs_string", "{\"global\":{\"tabs\":\"nope\"}}");
      ("global_null_cwd_null", "{\"global\":null,\"cwd\":null}");
      ("cwd_string", "{\"cwd\":\"nope\"}");
      ("cwd_entry_string", "{\"cwd\":{\"/proj\":\"nope\"}}");
      ("cwd_tabs_obj", "{\"cwd\":{\"/proj\":{\"tabs\":{\"a\":1}}}}");
      ("deep_nest", "{\"a\":{\"b\":{\"c\":[1,2,{\"sessionID\":\"x\"}]}}}");
      ("bad_items2", "{\"cwd\":{\"/proj\":{\"tabs\":[null,42,[],{\"sessionID\":null},{\"sessionID\":\"ok\",\"title\":null},{\"sessionID\":\"ok2\",\"title\":\"\"}]}}}");
      ("trailing_garbage", "[{\"sessionID\":\"x\"}] trailing");
      ("dup_keys", "{\"tabs\":[{\"sessionID\":\"first\"}],\"tabs\":[{\"sessionID\":\"second\"}]}");
      ("unicode_id", "[{\"sessionID\":\"\\u4e16\\u754c\",\"title\":\"caf\\u00e9 \\ud83d\\ude00\"}]");
      ("escaped_title", "[{\"sessionID\":\"esc\",\"title\":\"a\\\"b\\\\c\\nd\\te\"}]");
      ("whitespace_doc", "  \n\t [ { \"sessionID\" : \"ws\" , \"title\" : \"spaced\" } ] \n ");
      ("huge_title", "[{\"sessionID\":\"big\",\"title\":\"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"}]");
      ("many_tabs_file", "[{\"sessionID\":\"f0\",\"title\":\"File 0\"},{\"sessionID\":\"f1\",\"title\":\"File 1\"},{\"sessionID\":\"f2\",\"title\":\"File 2\"},{\"sessionID\":\"f3\",\"title\":\"File 3\"},{\"sessionID\":\"f4\",\"title\":\"File 4\"},{\"sessionID\":\"f5\",\"title\":\"File 5\"},{\"sessionID\":\"f6\",\"title\":\"File 6\"},{\"sessionID\":\"f7\",\"title\":\"File 7\"},{\"sessionID\":\"f8\",\"title\":\"File 8\"},{\"sessionID\":\"f9\",\"title\":\"File 9\"},{\"sessionID\":\"f10\",\"title\":\"File 10\"},{\"sessionID\":\"f11\",\"title\":\"File 11\"},{\"sessionID\":\"f12\",\"title\":\"File 12\"},{\"sessionID\":\"f13\",\"title\":\"File 13\"},{\"sessionID\":\"f14\",\"title\":\"File 14\"},{\"sessionID\":\"f15\",\"title\":\"File 15\"},{\"sessionID\":\"f16\",\"title\":\"File 16\"},{\"sessionID\":\"f17\",\"title\":\"File 17\"},{\"sessionID\":\"f18\",\"title\":\"File 18\"},{\"sessionID\":\"f19\",\"title\":\"File 19\"},{\"sessionID\":\"f20\",\"title\":\"File 20\"},{\"sessionID\":\"f21\",\"title\":\"File 21\"},{\"sessionID\":\"f22\",\"title\":\"File 22\"},{\"sessionID\":\"f23\",\"title\":\"File 23\"},{\"sessionID\":\"f24\",\"title\":\"File 24\"},{\"sessionID\":\"f25\",\"title\":\"File 25\"},{\"sessionID\":\"f26\",\"title\":\"File 26\"},{\"sessionID\":\"f27\",\"title\":\"File 27\"},{\"sessionID\":\"f28\",\"title\":\"File 28\"},{\"sessionID\":\"f29\",\"title\":\"File 29\"},{\"sessionID\":\"f30\",\"title\":\"File 30\"},{\"sessionID\":\"f31\",\"title\":\"File 31\"},{\"sessionID\":\"f32\",\"title\":\"File 32\"},{\"sessionID\":\"f33\",\"title\":\"File 33\"},{\"sessionID\":\"f34\",\"title\":\"File 34\"},{\"sessionID\":\"f35\",\"title\":\"File 35\"},{\"sessionID\":\"f36\",\"title\":\"File 36\"},{\"sessionID\":\"f37\",\"title\":\"File 37\"},{\"sessionID\":\"f38\",\"title\":\"File 38\"},{\"sessionID\":\"f39\",\"title\":\"File 39\"},{\"sessionID\":\"f40\",\"title\":\"File 40\"},{\"sessionID\":\"f41\",\"title\":\"File 41\"},{\"sessionID\":\"f42\",\"title\":\"File 42\"},{\"sessionID\":\"f43\",\"title\":\"File 43\"},{\"sessionID\":\"f44\",\"title\":\"File 44\"},{\"sessionID\":\"f45\",\"title\":\"File 45\"},{\"sessionID\":\"f46\",\"title\":\"File 46\"},{\"sessionID\":\"f47\",\"title\":\"File 47\"},{\"sessionID\":\"f48\",\"title\":\"File 48\"},{\"sessionID\":\"f49\",\"title\":\"File 49\"},{\"sessionID\":\"f50\",\"title\":\"File 50\"},{\"sessionID\":\"f51\",\"title\":\"File 51\"},{\"sessionID\":\"f52\",\"title\":\"File 52\"},{\"sessionID\":\"f53\",\"title\":\"File 53\"},{\"sessionID\":\"f54\",\"title\":\"File 54\"},{\"sessionID\":\"f55\",\"title\":\"File 55\"},{\"sessionID\":\"f56\",\"title\":\"File 56\"},{\"sessionID\":\"f57\",\"title\":\"File 57\"},{\"sessionID\":\"f58\",\"title\":\"File 58\"},{\"sessionID\":\"f59\",\"title\":\"File 59\"}]");
    ];
  let bom_path = root ^ "/ae10/tabs_bom.json" in
  write_file bom_path "\239\187\191[{\"sessionID\":\"bom\"}]";
  out_tabs "ae10.storage.tabs.bom.cwd"
    (load_stored_tabs ~path:bom_path ~directory:"/proj" ());
  save_stored_tabs ~path:bom_path ~directory:"/proj" [ make_tab "fresh" ];
  out_file "ae10.storage.tabs.bom.resaved" bom_path;
  List.iter
    (fun (name, content) ->
      let path = root ^ "/ae10/onboarding_" ^ name ^ ".json" in
      write_file path content;
      out_b ("ae10.storage.onboarding." ^ name)
        (onboarding_dismissed ~path ()))
    [
      ("array", "[]");
      ("number", "42");
      ("string", "\"yes\"");
      ("dismissed_string", "{\"dismissed\":\"true\"}");
      ("dismissed_one", "{\"dismissed\":1}");
      ("dismissed_null", "{\"dismissed\":null}");
      ("other_key", "{\"other\":true}");
      ("dup_true_false", "{\"dismissed\":true,\"dismissed\":false}");
      ("dup_false_true", "{\"dismissed\":false,\"dismissed\":true}");
      ("spaced_true", "  {\"dismissed\":true}  ");
      ("trailing", "{\"dismissed\":true}garbage");
      ("nested", "{\"dismissed\":{\"dismissed\":true}}");
    ];
  List.iter
    (fun (name, content) ->
      let path = root ^ "/ae10/view_" ^ name ^ ".json" in
      write_file path content;
      out_b ("ae10.storage.view." ^ name)
        (load_sidebar_open ~path "any.plugin"))
    [
      ("open_zero", "{\"open\":0}");
      ("open_one", "{\"open\":1}");
      ("open_null", "{\"open\":null}");
      ("open_array", "{\"open\":[]}");
      ("open_obj", "{\"open\":{}}");
      ("doc_false", "false");
      ("doc_true", "true");
      ("doc_array", "[]");
      ("doc_number", "0");
      ("dup_false_true", "{\"open\":false,\"open\":true}");
      ("dup_true_false", "{\"open\":true,\"open\":false}");
      ("other_key", "{\"closed\":true}");
      ("trailing", "{\"open\":false}xyz");
    ];
  List.iter
    (fun (name, plugin, open_) ->
      save_sidebar_open plugin open_;
      out_file ("ae10.save_sidebar_open.default." ^ name ^ ".file")
        (sidebar_view_path plugin);
      out_b ("ae10.save_sidebar_open.default." ^ name ^ ".load")
        (load_sidebar_open plugin))
    [
      ("mcp_closed", "opencode.sidebar.mcp", false);
      ("mcp_open", "opencode.sidebar.mcp", true);
      ("todo_open", "opencode.sidebar.todo", true);
      ("todo_closed", "opencode.sidebar.todo", false);
      ("custom_closed", "custom.plugin", false);
      ("empty_open", "", true);
      ("slash_closed", "a/b", false);
      ("space_open", "with space", true);
      ("unicode_closed", "\230\143\146\228\187\182.x", false);
    ];
  out_b "ae10.save_sidebar_open.default.mcp_cross" (load_mcp_open ());
  out_b "ae10.save_sidebar_open.default.todo_cross" (load_todo_open ());
  let deep = root ^ "/ae10/deep/deeper/view.json" in
  save_sidebar_open ~path:deep "custom.plugin" false;
  out_file "ae10.save_sidebar_open.deep.file" deep;
  out_b "ae10.save_sidebar_open.deep.load"
    (load_sidebar_open ~path:deep "custom.plugin");
  save_sidebar_open ~path:deep "custom.plugin" true;
  out_file "ae10.save_sidebar_open.deep.file2" deep;
  out_b "ae10.save_sidebar_open.deep.load2"
    (load_sidebar_open ~path:deep "custom.plugin");
  let corrupt_view = root ^ "/ae10/corrupt_view.json" in
  write_file corrupt_view "garbage{{{";
  save_sidebar_open ~path:corrupt_view "p" false;
  out_file "ae10.save_sidebar_open.overwrite_corrupt.file" corrupt_view;
  out_b "ae10.save_sidebar_open.overwrite_corrupt.load"
    (load_sidebar_open ~path:corrupt_view "p");
  let toggle_view = root ^ "/ae10/toggle_view.json" in
  List.iteri
    (fun i open_ ->
      save_sidebar_open ~path:toggle_view "p" open_;
      out_file (Printf.sprintf "ae10.save_sidebar_open.toggle.%d.file" i)
        toggle_view;
      out_b (Printf.sprintf "ae10.save_sidebar_open.toggle.%d.load" i)
        (load_sidebar_open ~path:toggle_view "p"))
    [ true; false; true; true; false ];
  let blocker = root ^ "/ae10/blocker" in
  write_file blocker "x";
  save_sidebar_open ~path:(blocker ^ "/view.json") "p" false;
  out_b "ae10.save_sidebar_open.blocked.exists"
    (Sys.file_exists (blocker ^ "/view.json"));
  out_b "ae10.save_sidebar_open.blocked.load"
    (load_sidebar_open ~path:(blocker ^ "/view.json") "p");
  save_sidebar_open ~path:(blocker ^ "/sub/view.json") "p" true;
  out_b "ae10.save_sidebar_open.blocked_deep.exists"
    (Sys.file_exists (blocker ^ "/sub/view.json"));
  let dir_path = root ^ "/ae10/a_directory" in
  ignore (Sys.command ("mkdir -p " ^ dir_path));
  save_sidebar_open ~path:dir_path "p" false;
  out_b "ae10.save_sidebar_open.dir_path.is_dir" (Sys.is_directory dir_path);
  out_b "ae10.save_sidebar_open.dir_path.load"
    (load_sidebar_open ~path:dir_path "p");
  dismiss_onboarding ~path:dir_path ();
  out_b "ae10.storage.dismiss_dir_path.load"
    (onboarding_dismissed ~path:dir_path ());
  save_stored_tabs ~path:dir_path ~directory:"/proj" [ make_tab "x" ];
  out_tabs "ae10.storage.save_tabs_dir_path.load"
    (load_stored_tabs ~path:dir_path ~directory:"/proj" ());
  List.iter
    (fun (scripts, subagents, shells) ->
      out
        (Printf.sprintf "ae10.busy_tab.%d.%d.%d" scripts subagents shells)
        (composer_tab_s (busy_tab ~scripts ~subagents ~shells)))
    [ (100, 0, 0); (0, 100, 0); (0, 0, 100); (-1, -1, -1); (0, -5, 3);
      (-5, 0, 3) ];
  let ae10_entries =
    [
      (Subagents, [ "line one\nline two\nline three"; "café agent 世界你好"; "👨‍👩‍👧‍👦 family agent"; ""; "   " ]);
      (Shell, [ "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"; "\027[31merror output\027[0m something failed"; "שלום مرحبا shell"; "paste\nrow 0\nrow 1\nrow 2\nrow 3\nrow 4\nrow 5\nrow 6\nrow 7\nrow 8\nrow 9" ]);
      (Scripts, [ "a​b‌c script"; "tab\there" ]);
      (Terminals, [ "世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界世界" ]);
    ]
  in
  let ae10_ids =
    [ (Subagents, [ "a1" ]); (Shell, [ "s1"; "s2"; "s3"; "s4"; "s5" ]) ]
  in
  let big =
    create_composer ~open_:true
      ~registered:[ Subagents; Shell; Scripts; Terminals ]
      ~entries:ae10_entries ~entry_ids:ae10_ids ()
  in
  out_composer "ae10.composer.big" big;
  List.iter
    (fun width ->
      out_lines
        (Printf.sprintf "ae10.composer.big.render.%d" width)
        (render_composer ~width big);
      out_lines
        (Printf.sprintf "ae10.composer.big.render_nocolor.%d" width)
        (render_composer ~color:false ~width big))
    [ 5; 10; 20; 42; 80; 120; 200 ];
  let keys =
    [ Down; Down; Down; Down; Down; Down; Up; Up; Return; Ctrl_d;
      Right; Down; Down; Down; Down; Return; Right; Down; Return;
      Right; Down; Down; Return; Left; Left; Left; Left; Up; Return ]
  in
  let _ =
    List.fold_left
      (fun c (i, key) ->
        let next, action = step_composer c key in
        out (Printf.sprintf "ae10.composer.sequence.%d.action" i)
          (composer_action_s action);
        out (Printf.sprintf "ae10.composer.sequence.%d.active" i)
          (composer_tab_s next.active_tab);
        out_i (Printf.sprintf "ae10.composer.sequence.%d.selected" i)
          next.selected;
        out_lines
          (Printf.sprintf "ae10.composer.sequence.%d.render" i)
          (render_composer ~width:42 next);
        next)
      big
      (List.mapi (fun i key -> (i, key)) keys)
  in
  List.iter
    (fun selected ->
      let c = { big with selected } in
      List.iter
        (fun (name, key) ->
          let next, action = step_composer c key in
          out
            (Printf.sprintf "ae10.composer.selected_%d.%s.action" selected
               name)
            (composer_action_s action);
          out_i
            (Printf.sprintf "ae10.composer.selected_%d.%s.selected" selected
               name)
            next.selected)
        [ ("down", Down); ("up", Up); ("return", Return);
          ("ctrl_d", Ctrl_d) ])
    [ -3; 5; 99 ];
  let many_entries =
    List.init 30 (fun i -> Printf.sprintf "command number %d --flag" i)
  in
  let many =
    create_composer ~open_:true ~registered:[ Shell ] ~default_tab:Shell
      ~entries:[ (Shell, many_entries) ] ()
  in
  List.iter
    (fun width ->
      out_lines
        (Printf.sprintf "ae10.composer.many.render.%d" width)
        (render_composer ~width many))
    [ 20; 42; 80 ];
  let _ =
    List.fold_left
      (fun c i ->
        let next, _ = step_composer c Down in
        out_i (Printf.sprintf "ae10.composer.many.down.%d" i) next.selected;
        next)
      many
      (List.init 35 (fun i -> i))
  in
  ()

let () =
  section_layout ();
  section_text ();
  section_sidebar ();
  section_tabs_model ();
  section_rails ();
  section_storage ();
  section_composer ();
  section_ae10 ();
  Printf.printf "done|1\n"

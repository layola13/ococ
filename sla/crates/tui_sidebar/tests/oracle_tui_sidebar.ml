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

let () =
  section_layout ();
  section_text ();
  section_sidebar ();
  section_tabs_model ();
  section_rails ();
  section_storage ();
  section_composer ();
  Printf.printf "done|1\n"

(* Differential oracle for tui_sidebar: runs the real
   lib/tui_sidebar.ml (oracle_src copy, with oracle_src faces of
   lib/tui_util.ml and lib/tui.ml and copies of lib/json.ml,
   lib/tui_theme.ml, lib/global_paths.ml) and prints one canonical
   line per case; the SLA harness mirrors it case-for-case.
   Rendered lines print with ESC shown as <ESC> and newline as
   <NL>; floats print as unsigned IEEE bits where the float
   itself is the payload. File-backed tab storage probes use
   real temp files; the harness mirrors the same file contents
   through the scripted-read seam. *)
open Tui_sidebar

let line label payload = Printf.printf "%s:%s\n" label payload

let esc s =
  let buf = Buffer.create (String.length s + 8) in
  String.iter
    (fun c ->
      if c = '\027' then Buffer.add_string buf "<ESC>"
      else if c = '\n' then Buffer.add_string buf "<NL>"
      else Buffer.add_char buf c)
    s;
  Buffer.contents buf

let show_lines label lines =
  line label (Printf.sprintf "count=%d" (List.length lines));
  List.iteri
    (fun i l -> line (Printf.sprintf "%s[%d]" label i) (esc l))
    lines

let show_strs label strs = show_lines label strs

let b = function true -> "true" | false -> "false"
let i = string_of_int
let bits f = Printf.sprintf "%Lu" (Int64.bits_of_float f)
let opt_i = function Some n -> i n | None -> "-"
let opt_s = function Some s -> esc s | None -> "-"

(* --- layout --- *)

let () =
  line "const.sidebar_width" (i sidebar_width);
  line "const.tabs_compact_width" (i tabs_compact_width);
  line "const.tabs_compact_breakpoint" (i tabs_compact_breakpoint);
  line "const.sidebar_max_width" (i sidebar_max_width);
  line "const.content_min_width" (i content_min_width);
  line "const.content_preferred_width" (i content_preferred_width);
  line "const.panel_split_min_width" (i panel_split_min_width);
  List.iter
    (fun total ->
      line
        (Printf.sprintf "fit.default.%d" total)
        (b (tabs_fit_vertically total)))
    [ 0; 41; 42; 105; 106; 107; 200 ];
  List.iter
    (fun (w, total) ->
      line
        (Printf.sprintf "fit.%d.%d" w total)
        (b (tabs_fit_vertically ~width:w total)))
    [ (10, 73); (10, 74); (100, 163); (100, 164); (0, 64) ];
  List.iter
    (fun (w, total) ->
      line
        (Printf.sprintf "clamp_tabs.%d.%d" w total)
        (i (clamp_tabs_width w total)))
    [
      (42, 200); (100, 200); (1, 200); (0, 200); (-5, 200); (42, 42);
      (42, 30); (72, 116); (73, 116); (10, 50); (5, 48); (6, 49);
      (42, 0); (42, -10); (200, 1000);
    ];
  List.iter
    (fun (w, total) ->
      line
        (Printf.sprintf "clamp_pane.%d.%d" w total)
        (i (clamp_pane_width w total)))
    [
      (42, 200); (10, 100); (100, 100); (24, 48); (23, 48); (1, 10);
      (50, 30); (30, 61); (0, 0); (5, 1); (100, 88); (100, 87);
      (-3, 100); (60, 119); (60, 120);
    ]

(* --- text width / truncate / pad --- *)

let texts =
  [
    ("empty", "");
    ("ascii", "abc");
    ("cjk", "中文测试");
    ("emoji", "😀");
    ("combining", "e\204\129");
    ("zwj", "👨‍👩‍👧");
    ("flag", "🇺🇸");
    ("keycap", "1️⃣");
    ("vs16", "❤️");
    ("ansi", "\027[31mred\027[0m");
    ("ansi_osc", "\027]8;;http://x\007link\027]8;;\007");
    ("tab", "a\tb");
    ("invalid", "\255\254a");
    ("spinner", "⠋⠙⠹");
    ("glyphs", "▼▶•✓");
    ("branch", "⎇");
    ("search", "⌕");
    ("ellipsis", "…");
    ("fullwidth", "ＡＢ");
    ("jamo", "\225\132\128\225\133\161");
    ("mixed", "a😀b");
    ("zwsp", "a\226\128\139b");
    ("copy", "\226\167\137");
    ("ctrl", "a\001b");
    ("del", "a\127b");
    ("nbsp", "a\194\160b");
    ("skin", "👍🏽");
    ("half", "ｱｲ");
    ("arabic", "مرحبا");
    ("hebrew_comb", "\215\169\214\176");
    ("indic", "\224\164\149\224\165\141\224\164\183");
    ("ri3", "🇦🇧🇨");
    ("hangul", "한글");
    ("vs15", "❤︎");
    ("esc_only", "\027[1m\027[0m");
  ]

let () =
  List.iter
    (fun (name, s) ->
      line ("width." ^ name) (i (text_width s));
      List.iter
        (fun w ->
          line
            (Printf.sprintf "truncate.%s.%d" name w)
            (esc (truncate w s)))
        [ -1; 0; 1; 2; 3; 5; 10 ];
      List.iter
        (fun w ->
          line (Printf.sprintf "pad.%s.%d" name w) (esc (pad w s)))
        [ 0; 1; 3; 8 ])
    texts

(* --- wrap / wrap_chars --- *)

let wrap_cases =
  [
    ("empty", "");
    ("hello", "hello world foo");
    ("doublespace", "a  b");
    ("nl_only", "\n");
    ("nl_gaps", "x\n\ny");
    ("longword", "abcdefghijklmnop");
    ("cjk_words", "中文 测试 中文测试中文");
    ("trailing", "abc ");
    ("leading", " abc");
    ("exact", "abcde fghij");
    ("mixed_long", "hi abcdefghij there");
    ("emoji_words", "😀😀 😀");
    ("spaces", "   ");
    ("nl_words", "one two\nthree four five");
    ("ansi_word", "\027[31mred\027[0m plain");
  ]

let () =
  (* width 1 with wide graphemes never terminates in the original
     (truncate 1 of a width-2 grapheme is "", so the hard-split
     tail equals the word); those cases are excluded. *)
  List.iter
    (fun (name, s) ->
      let widths =
        if name = "cjk_words" || name = "emoji_words" then
          [ -1; 0; 3; 5; 10 ]
        else [ -1; 0; 1; 3; 5; 10 ]
      in
      List.iter
        (fun w ->
          show_strs
            (Printf.sprintf "wrap.%s.%d" name w)
            (wrap w s);
          show_strs
            (Printf.sprintf "wrap_chars.%s.%d" name w)
            (wrap_chars w s))
        widths)
    wrap_cases

(* --- group_thousands / money --- *)

let () =
  List.iter
    (fun n -> line (Printf.sprintf "group.%d" n) (group_thousands n))
    [
      0; 1; 12; 123; 1234; 12345; 123456; 1234567; 12345678; -1; -12;
      -123; -1234; -1234567; 1000; 1000000; 999; 100; min_int; max_int;
    ];
  List.iter
    (fun (name, f) -> line ("money." ^ name) (money f))
    [
      ("zero", 0.); ("negzero", -0.); ("one25", 1.25);
      ("big", 1234.5); ("neg", -5.5); ("r004", 0.004);
      ("r005", 0.005); ("r015", 0.015); ("r2675", 2.675);
      ("r999", 999999.999); ("negcent", -0.01); ("million", 1000000.);
      ("third", 0.30000000000000004); ("half", 0.5);
      ("r125", 1.005); ("r235", 2.345); ("neg_half", -0.005);
      ("small", 0.001); ("big2", 123456789.12); ("r045", 0.045);
      ("r055", 0.055); ("r065", 0.065); ("r075", 0.075);
      ("r085", 0.085); ("r095", 0.095); ("neg999", -999.999);
      ("inf", infinity); ("neginf", neg_infinity); ("nan", nan);
      ("huge", 5e16); ("huge2", 1e20);
      ("wrap62", 46116860184273879.04); ("tiny", 1e-310);
      ("submin", 5e-324);
    ]

(* --- markers / labels --- *)

let () =
  List.iter
    (fun (name, st) -> line ("todo_marker." ^ name) (todo_marker st))
    [
      ("pending", Pending); ("in_progress", In_progress);
      ("completed", Completed); ("cancelled", Cancelled);
    ];
  List.iter
    (fun (name, st) -> line ("mcp_label." ^ name) (mcp_status_label st))
    [
      ("connected", Connected); ("pending", Pending_mcp);
      ("failed", Failed); ("disabled", Disabled);
      ("needs_auth", Needs_auth);
    ]

(* --- truncate_file_path --- *)

let () =
  List.iter
    (fun (name, p) ->
      List.iter
        (fun w ->
          line
            (Printf.sprintf "tfp.%s.%d" name w)
            (esc (Tui_util.truncate_file_path p w)))
        [ -1; 0; 1; 2; 5; 10; 38; 100 ])
    [
      ("empty", "");
      ("root", "/");
      ("one", "/a");
      ("deep", "/a/b/c/d/e/f/g/h/i/j");
      ("home", "~/proj:main");
      ("drive", "C:\\Users\\x\\file.txt");
      ("drive_fwd", "D:/x/y/z/w/v/u/t/s");
      ("unc", "\\\\host\\share\\dir\\file");
      ("unc_fwd", "//host/share/dir/file.txt");
      ("rel", "a/b/c");
      ("ext", "/very/long/path/to/verylongnamefile.tar.gz");
      ("dotfile", "/home/u/.hiddenlongname");
      ("win_rel", "a\\b\\c\\d\\e\\f\\g\\h");
      ("longbase", "/short/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
      ("trailing", "/a/b/c/");
      ("dots", "/a/./b/../c/d");
      ("cjk", "/中文/路径/文件名称很长很长很长.txt");
      ("onlybase", "justafilenamewithoutpath.txt");
      ("unc_noshare", "\\\\host");
      ("drive_only", "C:\\");
    ]

(* --- sidebar sections and rendering --- *)

let sidebar_show label s =
  line (label ^ ".visible") (b s.visible);
  line (label ^ ".title") (esc s.title);
  line (label ^ ".title_pending") (b s.title_pending);
  line (label ^ ".tokens") (opt_i s.tokens);
  line (label ^ ".percent") (opt_i s.percent);
  line (label ^ ".cost") (bits s.cost);
  line (label ^ ".limit_left")
    (match s.limit_left with Some f -> bits f | None -> "-");
  line (label ^ ".limit_danger") (b s.limit_danger);
  line (label ^ ".mcp_open") (b s.mcp_open);
  line (label ^ ".todo_open") (b s.todo_open);
  line (label ^ ".onboarding") (b s.onboarding);
  line (label ^ ".scroll") (i s.scroll);
  line (label ^ ".directory") (opt_s s.directory);
  line (label ^ ".color_enabled") (b s.color_enabled);
  line (label ^ ".mcp_count") (i (List.length s.mcp));
  line (label ^ ".todo_count") (i (List.length s.todos))

let () = sidebar_show "create.default" (create_sidebar ())

let full_sidebar ?(color_enabled = false) () =
  create_sidebar ~title:"Fix the parser" ~tokens:123456 ~percent:42
    ~cost:1.25 ~limit_left:9.5
    ~mcp:
      [
        { name = "github"; status = Connected };
        { name = "linear"; status = Failed };
      ]
    ~todos:
      [
        { content = "Write code"; status = Completed };
        { content = "Run tests"; status = In_progress };
      ]
    ~directory:"~/proj:main" ~color_enabled ()

let () =
  let s = full_sidebar () in
  show_lines "render.full.42x30" (render_sidebar ~height:30 s);
  show_lines "render.full.color.42x30"
    (render_sidebar ~height:30 (full_sidebar ~color_enabled:true ()));
  show_lines "render.full.20x12" (render_sidebar ~width:20 ~height:12 s);
  show_lines "render.full.10x8" (render_sidebar ~width:10 ~height:8 s);
  show_lines "render.full.5x5" (render_sidebar ~width:5 ~height:5 s);
  show_lines "render.full.1x3" (render_sidebar ~width:1 ~height:3 s);
  show_lines "render.full.42x1" (render_sidebar ~height:1 s);
  show_lines "render.full.42x2" (render_sidebar ~height:2 s);
  show_lines "render.full.0x0" (render_sidebar ~width:0 ~height:0 s);
  show_lines "content.full" (content_rows ~width:42 s);
  show_lines "content.full.color"
    (content_rows ~width:42 (full_sidebar ~color_enabled:true ()));
  show_lines "section.context" (context_section ~width:42 s);
  show_lines "section.limit" (limit_section ~width:42 s);
  show_lines "section.mcp" (mcp_section ~width:42 s);
  show_lines "section.todo" (todo_section ~width:42 s)

let () =
  let bare = create_sidebar ~color_enabled:false () in
  show_lines "render.bare.42x10" (render_sidebar ~height:10 bare);
  show_lines "render.bare.color.42x10"
    (render_sidebar ~height:10 (create_sidebar ()));
  show_lines "content.bare" (content_rows ~width:42 bare);
  let invis = create_sidebar ~visible:false ~color_enabled:false () in
  show_lines "render.invisible" (render_sidebar ~height:4 invis);
  let ctx_only =
    create_sidebar ~tokens:500 ~color_enabled:false ()
  in
  show_lines "section.context.tokens_only"
    (context_section ~width:42 ctx_only);
  let pct_only =
    create_sidebar ~percent:50 ~cost:2.5 ~color_enabled:false ()
  in
  show_lines "section.context.pct_only"
    (context_section ~width:42 pct_only);
  let cost_only = create_sidebar ~cost:0.75 ~color_enabled:false () in
  show_lines "section.context.cost_only"
    (context_section ~width:42 cost_only);
  let neg_cost =
    create_sidebar ~cost:(-1.) ~color_enabled:false ()
  in
  show_lines "section.context.neg_cost"
    (context_section ~width:42 neg_cost);
  let zero_tokens =
    create_sidebar ~tokens:0 ~percent:0 ~color_enabled:false ()
  in
  show_lines "section.context.zero"
    (context_section ~width:42 zero_tokens);
  let danger =
    create_sidebar ~limit_left:(-3.25) ~limit_danger:true
      ~color_enabled:true ()
  in
  show_lines "section.limit.danger" (limit_section ~width:42 danger);
  show_lines "section.limit.none" (limit_section ~width:42 bare)

let mcp5 =
  [
    { name = "alpha"; status = Connected };
    { name = "beta-server-with-long-name"; status = Pending_mcp };
    { name = "gamma"; status = Failed };
    { name = "delta"; status = Disabled };
    { name = "epsilon"; status = Needs_auth };
  ]

let todo5 =
  [
    { content = "First task"; status = Pending };
    {
      content =
        "Second task with a much longer description that wraps around";
      status = In_progress;
    };
    { content = "Third"; status = Completed };
    { content = "Fourth cancelled item"; status = Cancelled };
    { content = "Multi\nline\ncontent"; status = Pending };
  ]

let () =
  let open5 =
    create_sidebar ~mcp:mcp5 ~todos:todo5 ~color_enabled:false ()
  in
  show_lines "section.mcp.open5" (mcp_section ~width:42 open5);
  show_lines "section.mcp.open5.color"
    (mcp_section ~width:42
       (create_sidebar ~mcp:mcp5 ~color_enabled:true ()));
  show_lines "section.mcp.open5.narrow" (mcp_section ~width:16 open5);
  show_lines "section.todo.open5" (todo_section ~width:42 open5);
  show_lines "section.todo.open5.color"
    (todo_section ~width:42
       (create_sidebar ~todos:todo5 ~color_enabled:true ()));
  show_lines "section.todo.open5.narrow" (todo_section ~width:14 open5);
  let closed5 =
    create_sidebar ~mcp:mcp5 ~mcp_open:false ~todos:todo5
      ~todo_open:false ~color_enabled:false ()
  in
  show_lines "section.mcp.closed5" (mcp_section ~width:42 closed5);
  show_lines "section.todo.closed5" (todo_section ~width:42 closed5);
  let two_closed =
    create_sidebar
      ~mcp:[ { name = "a"; status = Connected }; { name = "b"; status = Failed } ]
      ~mcp_open:false
      ~todos:
        [
          { content = "a"; status = Pending };
          { content = "b"; status = Completed };
        ]
      ~todo_open:false ~color_enabled:false ()
  in
  show_lines "section.mcp.two_closed" (mcp_section ~width:42 two_closed);
  show_lines "section.todo.two_closed"
    (todo_section ~width:42 two_closed);
  let three =
    create_sidebar
      ~mcp:
        [
          { name = "a"; status = Connected };
          { name = "b"; status = Failed };
          { name = "c"; status = Needs_auth };
        ]
      ~mcp_open:false
      ~todos:
        [
          { content = "a"; status = Pending };
          { content = "b"; status = In_progress };
          { content = "c"; status = Completed };
        ]
      ~todo_open:false ~color_enabled:false ()
  in
  show_lines "section.mcp.three_closed" (mcp_section ~width:42 three);
  show_lines "section.todo.three_closed" (todo_section ~width:42 three);
  let empty_todo =
    create_sidebar
      ~todos:[ { content = ""; status = Pending } ]
      ~color_enabled:false ()
  in
  show_lines "section.todo.empty_content"
    (todo_section ~width:42 empty_todo);
  let cjk_todo =
    create_sidebar
      ~todos:
        [ { content = "中文任务内容需要换行处理中文任务"; status = Pending } ]
      ~color_enabled:false ()
  in
  show_lines "section.todo.cjk" (todo_section ~width:20 cjk_todo);
  (* toggles *)
  let t2 = toggle_mcp two_closed in
  line "toggle.mcp.two" (b t2.mcp_open);
  let t5 = toggle_mcp closed5 in
  line "toggle.mcp.five" (b t5.mcp_open);
  let t5b = toggle_mcp t5 in
  line "toggle.mcp.five_twice" (b t5b.mcp_open);
  let tt2 = toggle_todo two_closed in
  line "toggle.todo.two" (b tt2.todo_open);
  let tt5 = toggle_todo closed5 in
  line "toggle.todo.five" (b tt5.todo_open)

let () =
  let ob = create_sidebar ~onboarding:true ~color_enabled:false () in
  show_lines "onboarding.h21" (onboarding_lines ~width:42 ~height:21 ob);
  show_lines "onboarding.h22" (onboarding_lines ~width:42 ~height:22 ob);
  show_lines "onboarding.h22.color"
    (onboarding_lines ~width:42 ~height:22
       (create_sidebar ~onboarding:true ()));
  show_lines "onboarding.w20" (onboarding_lines ~width:20 ~height:30 ob);
  show_lines "onboarding.w12" (onboarding_lines ~width:12 ~height:30 ob);
  show_lines "onboarding.w8" (onboarding_lines ~width:8 ~height:30 ob);
  show_lines "render.onboarding.dir"
    (render_sidebar ~height:30
       (create_sidebar ~onboarding:true ~directory:"/some/dir:feat"
          ~color_enabled:false ()));
  show_lines "render.onboarding.short"
    (render_sidebar ~height:20 ob);
  let long_title =
    create_sidebar
      ~title:"A very long session title that wraps across rows here"
      ~color_enabled:false ()
  in
  show_lines "render.long_title" (render_sidebar ~height:12 long_title);
  let pending_title =
    create_sidebar ~title:"Pending title" ~title_pending:true
      ~color_enabled:true ()
  in
  show_lines "render.pending_title" (render_sidebar ~height:8 pending_title);
  let cjk_title =
    create_sidebar ~title:"中文标题中文标题中文标题中文标题中文标题"
      ~color_enabled:false ()
  in
  show_lines "render.cjk_title" (render_sidebar ~height:10 cjk_title);
  let empty_title = create_sidebar ~title:"" ~color_enabled:false () in
  show_lines "render.empty_title" (render_sidebar ~height:6 empty_title);
  let nl_title =
    create_sidebar ~title:"line one\nline two" ~color_enabled:false ()
  in
  show_lines "render.nl_title" (render_sidebar ~height:8 nl_title)

(* scroll behavior *)

let () =
  let s =
    create_sidebar ~tokens:100 ~cost:1. ~limit_left:5. ~mcp:mcp5
      ~todos:todo5 ~color_enabled:false ()
  in
  List.iter
    (fun (bh, sc) ->
      let s2 = { s with scroll = sc } in
      line
        (Printf.sprintf "clamp_scroll.%d.%d" bh sc)
        (i (clamp_sidebar_scroll ~body_height:bh s2)))
    [
      (10, 0); (10, 1); (10, 5); (10, 999); (10, -3); (0, 5); (100, 5);
      (1, 3); (20, 7);
    ];
  List.iter
    (fun (bh, delta) ->
      let s2 = scroll_sidebar ~body_height:bh ~delta s in
      line
        (Printf.sprintf "scroll_sidebar.%d.%d" bh delta)
        (i s2.scroll))
    [ (10, 3); (10, -1); (10, 100); (0, 5); (5, 2) ];
  show_lines "render.scrolled.3"
    (render_sidebar ~height:20 { s with scroll = 3 });
  show_lines "render.scrolled.color"
    (render_sidebar ~height:20
       { s with scroll = 5; color_enabled = true });
  show_lines "render.scrolled.max"
    (render_sidebar ~height:20 { s with scroll = 999 });
  show_lines "render.scrolled.neg"
    (render_sidebar ~height:20 { s with scroll = -2 })

(* sidebar_hit *)

let hit_show = function
  | Hit_mcp_header -> "mcp_header"
  | Hit_todo_header -> "todo_header"
  | Hit_mcp_row name -> "mcp_row:" ^ name
  | Hit_none -> "none"

let () =
  let s = full_sidebar () in
  List.iter
    (fun y ->
      line
        (Printf.sprintf "hit.full.y%d" y)
        (hit_show (sidebar_hit ~width:42 ~height:30 s ~x:5 ~y)))
    (List.init 30 (fun y -> y));
  List.iter
    (fun (x, y) ->
      line
        (Printf.sprintf "hit.full.x%d.y%d" x y)
        (hit_show (sidebar_hit ~width:42 ~height:30 s ~x ~y)))
    [ (-1, 5); (42, 5); (0, 0); (41, 29); (0, -1); (0, 30) ];
  let s5 =
    create_sidebar ~tokens:100 ~mcp:mcp5 ~todos:todo5
      ~directory:"/d" ~color_enabled:false ()
  in
  List.iter
    (fun y ->
      line
        (Printf.sprintf "hit.s5.y%d" y)
        (hit_show (sidebar_hit ~width:42 ~height:24 s5 ~x:3 ~y)))
    (List.init 24 (fun y -> y));
  let s5s = { s5 with scroll = 4 } in
  List.iter
    (fun y ->
      line
        (Printf.sprintf "hit.s5scroll.y%d" y)
        (hit_show (sidebar_hit ~width:42 ~height:24 s5s ~x:3 ~y)))
    (List.init 24 (fun y -> y));
  let ob =
    create_sidebar ~mcp:mcp5 ~onboarding:true ~directory:"/d"
      ~color_enabled:false ()
  in
  List.iter
    (fun y ->
      line
        (Printf.sprintf "hit.ob.y%d" y)
        (hit_show (sidebar_hit ~width:42 ~height:30 ob ~x:3 ~y)))
    (List.init 30 (fun y -> y));
  let invis = create_sidebar ~visible:false () in
  line "hit.invisible"
    (hit_show (sidebar_hit ~width:42 ~height:30 invis ~x:3 ~y:5));
  let long_title =
    create_sidebar ~title:"A very long session title that wraps"
      ~mcp:mcp5 ~color_enabled:false ()
  in
  List.iter
    (fun y ->
      line
        (Printf.sprintf "hit.longtitle.y%d" y)
        (hit_show (sidebar_hit ~width:42 ~height:20 long_title ~x:3 ~y)))
    (List.init 20 (fun y -> y))

(* drop_last_cell / sidebar_line *)

let () =
  List.iter
    (fun (name, s) -> line ("drop." ^ name) (esc (drop_last_cell s)))
    [
      ("plain", "hello");
      ("empty", "");
      ("one", "x");
      ("styled", "\027[38;2;1;2;3mabc\027[0m");
      ("esc_only", "\027[0m");
      ("multibyte", "ab😀");
      ("trailing_esc", "ab\027[0m");
      ("cjk", "中文");
    ];
  let s = create_sidebar ~color_enabled:true () in
  let fg = s.theme.text_base in
  List.iter
    (fun (name, w, bold, text) ->
      line ("sbline." ^ name)
        (esc (sidebar_line ~width:w s fg bold text)))
    [
      ("w42", 42, true, "Hello");
      ("w42plain", 42, false, "Hello");
      ("w0", 0, false, "Hello");
      ("w1", 1, false, "Hello");
      ("w3", 3, false, "Hello");
      ("w4", 4, false, "Hello");
      ("empty", 42, false, "");
      ("cjk", 10, false, "中文中文中文");
    ];
  let soff = create_sidebar ~color_enabled:false () in
  line "sbline.coloroff"
    (esc (sidebar_line ~width:42 soff fg true "Hello"));
  line "sbline.color_override_off"
    (esc (sidebar_line ~color:false ~width:42 s fg true "Hello"));
  line "sbblank.color" (esc (sidebar_blank ~width:42 s));
  line "sbblank.off" (esc (sidebar_blank ~width:10 soff))

(* --- tabs model --- *)

let tab_show t =
  t.session_id ^ "|" ^ opt_s t.title ^ "|" ^ esc t.detail ^ "|"
  ^ (match t.unread with
     | Some Activity -> "activity"
     | Some Error_unread -> "error"
     | None -> "-")
  ^ "|" ^ b t.busy ^ "|"
  ^ (match t.attention with
     | Some Attention_permission -> "permission"
     | Some Attention_question -> "question"
     | None -> "-")
  ^ "|" ^ b t.draft

let tabs_show tabs = String.concat ";" (List.map tab_show tabs)

let ids_show tabs =
  String.concat "," (List.map (fun t -> t.session_id) tabs)

let () =
  let mk = make_tab in
  List.iter
    (fun (name, t, frame) ->
      line ("marker." ^ name) (esc (tab_marker ~frame t)))
    [
      ("perm", mk ~attention:Attention_permission "s", 0);
      ("quest", mk ~attention:Attention_question "s", 0);
      ("busy0", mk ~busy:true "s", 0);
      ("busy9", mk ~busy:true "s", 9);
      ("busy10", mk ~busy:true "s", 10);
      ("busyneg", mk ~busy:true "s", -1);
      ("busy25", mk ~busy:true "s", 25);
      ("busy_perm", mk ~busy:true ~attention:Attention_permission "s", 3);
      ("err", mk ~unread:Error_unread "s", 0);
      ("act", mk ~unread:Activity "s", 0);
      ("draft", mk ~draft:true "s", 0);
      ("plain", mk "s", 0);
      ("busy_err", mk ~busy:true ~unread:Error_unread "s", 1);
    ];
  line "tab_title.none" (tab_title (mk "s"));
  line "tab_title.some" (tab_title (mk ~title:"T" "s"));
  line "tab_title.empty" (tab_title (mk ~title:"" "s"));
  line "new_session_tab_title" new_session_tab_title;
  List.iter
    (fun (name, p, c, d, w) ->
      line ("tab_detail." ^ name)
        (esc (tab_detail ~project:p ~current:c ~default_branch:d ~worktree:w)))
    [
      ("branch", "proj", Some "feat", Some "main", true);
      ("same", "proj", Some "main", Some "main", true);
      ("nowt", "proj", Some "feat", Some "main", false);
      ("noproj", "", Some "feat", Some "main", true);
      ("nocur", "proj", None, Some "main", true);
      ("nodef", "proj", Some "feat", None, true);
      ("empty", "", None, None, false);
      ("both_none_wt", "", None, None, true);
    ]

let () =
  let t1 = make_tab ~title:"One" "ses_1" in
  let t2 = make_tab ~title:"Two" "ses_2" in
  let t1dup = make_tab ~title:"OneDup" "ses_1" in
  let t3 = make_tab "ses_3" in
  line "dedupe.basic" (tabs_show (dedupe_tabs [ t1; t2; t1dup; t3; t2 ]));
  line "dedupe.empty" (tabs_show (dedupe_tabs []));
  line "dedupe.nodup" (ids_show (dedupe_tabs [ t1; t2; t3 ]));
  line "open.new" (ids_show (open_tab [ t1; t2 ] t3));
  line "open.existing_title"
    (tabs_show (open_tab [ t1; t2 ] (make_tab ~title:"New" "ses_2")));
  line "open.existing_notitle"
    (tabs_show (open_tab [ t1; t2 ] (make_tab "ses_2")));
  line "open.existing_emptytitle"
    (tabs_show (open_tab [ t1; t2 ] (make_tab ~title:"" "ses_2")));
  line "open.empty" (ids_show (open_tab [] t1));
  let close_show tabs id =
    let kept, next = close_tab tabs id in
    ids_show kept ^ "->" ^ opt_s next
  in
  line "close.first" (close_show [ t1; t2; t3 ] "ses_1");
  line "close.middle" (close_show [ t1; t2; t3 ] "ses_2");
  line "close.last" (close_show [ t1; t2; t3 ] "ses_3");
  line "close.only" (close_show [ t1 ] "ses_1");
  line "close.missing" (close_show [ t1; t2 ] "nope");
  line "close.empty" (close_show [] "ses_1")

let () =
  let mk id = make_tab id in
  let stack_show stack =
    String.concat ";"
      (List.map (fun e -> e.tab.session_id ^ "@" ^ i e.index) stack)
  in
  let st = record_closed [] (mk "a") 0 in
  line "record.one" (stack_show st);
  let st = record_closed st (mk "b") 1 in
  let st = record_closed st (mk "a") 5 in
  line "record.dedupe" (stack_show st);
  let big =
    List.fold_left
      (fun acc n -> record_closed acc (mk ("s" ^ i n)) n)
      [] (List.init 27 (fun n -> n))
  in
  line "record.limit" (stack_show big);
  line "closed_tab_limit" (i closed_tab_limit);
  let reopen_show stack tabs =
    let stack2, tabs2, id = reopen_tab stack tabs in
    stack_show stack2 ^ "|" ^ (match tabs2 with
      | Some ts -> ids_show ts | None -> "-") ^ "|" ^ opt_s id
  in
  line "reopen.empty" (reopen_show [] [ mk "x" ]);
  line "reopen.basic"
    (reopen_show [ { tab = mk "a"; index = 1 } ] [ mk "x"; mk "y" ]);
  line "reopen.clamp"
    (reopen_show [ { tab = mk "a"; index = 99 } ] [ mk "x" ]);
  line "reopen.zero"
    (reopen_show [ { tab = mk "a"; index = 0 } ] [ mk "x" ]);
  line "reopen.skip_open"
    (reopen_show
       [ { tab = mk "a"; index = 0 }; { tab = mk "b"; index = 1 } ]
       [ mk "b"; mk "x" ]);
  line "reopen.all_open"
    (reopen_show [ { tab = mk "a"; index = 0 } ] [ mk "a" ]);
  let reopen_id_show stack tabs id =
    let stack2, tabs2, id2 = reopen_tab_by_id stack tabs id in
    stack_show stack2 ^ "|" ^ (match tabs2 with
      | Some ts -> ids_show ts | None -> "-") ^ "|" ^ opt_s id2
  in
  line "reopen_id.basic"
    (reopen_id_show
       [ { tab = mk "a"; index = 0 }; { tab = mk "b"; index = 2 } ]
       [ mk "x"; mk "y" ] "b");
  line "reopen_id.missing"
    (reopen_id_show [ { tab = mk "a"; index = 0 } ] [ mk "x" ] "z");
  line "reopen_id.already_open"
    (reopen_id_show [ { tab = mk "a"; index = 0 } ] [ mk "a"; mk "x" ] "a");
  let tabs = [ mk "a"; mk "b"; mk "c"; mk "d" ] in
  line "move.front" (ids_show (move_tab tabs "c" 0));
  line "move.back" (ids_show (move_tab tabs "a" 3));
  line "move.same" (ids_show (move_tab tabs "b" 1));
  line "move.missing" (ids_show (move_tab tabs "z" 0));
  line "move.neg" (ids_show (move_tab tabs "d" (-5)));
  line "move.over" (ids_show (move_tab tabs "a" 99));
  line "move.empty" (ids_show (move_tab [] "a" 0));
  let cycle_show ?matches tabs active dir =
    match cycle_tab ?matches tabs active dir with
    | Some t -> t.session_id
    | None -> "-"
  in
  line "cycle.fwd" (cycle_show tabs "a" 1);
  line "cycle.fwd_wrap" (cycle_show tabs "d" 1);
  line "cycle.back" (cycle_show tabs "a" (-1));
  line "cycle.back_wrap" (cycle_show tabs "b" (-1));
  line "cycle.missing_fwd" (cycle_show tabs "z" 1);
  line "cycle.missing_back" (cycle_show tabs "z" (-1));
  line "cycle.empty" (cycle_show [] "a" 1);
  line "cycle.single" (cycle_show [ mk "a" ] "a" 1);
  let unread_tabs =
    [
      mk "a";
      make_tab ~unread:Activity "b";
      mk "c";
      make_tab ~unread:Error_unread "d";
    ]
  in
  let unread_match t = t.unread <> None in
  line "cycle.unread_fwd"
    (cycle_show ~matches:unread_match unread_tabs "a" 1);
  line "cycle.unread_fwd2"
    (cycle_show ~matches:unread_match unread_tabs "b" 1);
  line "cycle.unread_back"
    (cycle_show ~matches:unread_match unread_tabs "a" (-1));
  line "cycle.unread_none"
    (cycle_show ~matches:unread_match tabs "a" 1)

let () =
  let hist_show (h : tab_history) =
    String.concat "," h.entries ^ "@" ^ i h.index
  in
  line "history.empty" (hist_show empty_history);
  let h = record_history empty_history "a" in
  line "history.one" (hist_show h);
  let h = record_history h "b" in
  let h = record_history h "b" in
  line "history.dup_current" (hist_show h);
  let h = record_history h "c" in
  let h_back, moved = move_history h [ make_tab "a"; make_tab "b"; make_tab "c" ] (-1) in
  line "history.back" (hist_show h_back ^ "->" ^ opt_s moved);
  let h_back2, moved2 =
    move_history h_back [ make_tab "a"; make_tab "b"; make_tab "c" ] (-1)
  in
  line "history.back2" (hist_show h_back2 ^ "->" ^ opt_s moved2);
  let h_fwd, moved3 =
    move_history h_back2 [ make_tab "a"; make_tab "b"; make_tab "c" ] 1
  in
  line "history.fwd" (hist_show h_fwd ^ "->" ^ opt_s moved3);
  let h_trunc = record_history h_back "z" in
  line "history.truncate" (hist_show h_trunc);
  let _, moved4 = move_history h [ make_tab "a" ] (-1) in
  line "history.skip_closed" (opt_s moved4);
  let h_none, moved5 = move_history h [] (-1) in
  line "history.none" (hist_show h_none ^ "->" ^ opt_s moved5);
  let big =
    List.fold_left
      (fun acc n -> record_history acc ("s" ^ i n))
      empty_history (List.init 105 (fun n -> n))
  in
  line "history.cap" (hist_show big)

let state_show st =
  "tabs=" ^ ids_show st.tabs ^ " active=" ^ st.active ^ " closed="
  ^ String.concat ","
      (List.map (fun e -> e.tab.session_id ^ "@" ^ i e.index) st.closed)
  ^ " hist=" ^ String.concat "," (st.history : tab_history).entries ^ "@"
  ^ i st.history.index

let action_show = function
  | Activate id -> "activate:" ^ id
  | Closed id -> "closed:" ^ id
  | Reopened id -> "reopened:" ^ id
  | No_tab_action -> "none"

let () =
  let mk id = make_tab id in
  let tabs = [ mk "a"; mk "b"; mk "c" ] in
  line "pin.first" (ids_show (pin_active tabs "a"));
  line "pin.middle" (ids_show (pin_active tabs "b"));
  line "pin.last" (ids_show (pin_active tabs "c"));
  line "pin.missing" (ids_show (pin_active tabs "z"));
  line "pin.dup" (ids_show (pin_active [ mk "a"; mk "b"; mk "a" ] "b"));
  line "rotate.middle" (ids_show (rotate_to_front tabs "b"));
  line "rotate.last" (ids_show (rotate_to_front tabs "c"));
  line "rotate.first" (ids_show (rotate_to_front tabs "a"));
  line "rotate.missing" (ids_show (rotate_to_front tabs "z"));
  let st = create_tabs tabs "a" in
  line "create_tabs" (state_show st);
  let st_dup = create_tabs [ mk "a"; mk "b"; mk "a" ] "a" in
  line "create_tabs.dup" (state_show st_dup);
  let st2, act = activate st "c" in
  line "activate.c" (state_show st2 ^ " " ^ action_show act);
  let st3, act = activate st "z" in
  line "activate.missing" (state_show st3 ^ " " ^ action_show act);
  let st4, act = activate_cyclic st "b" in
  line "activate_cyclic.b" (state_show st4 ^ " " ^ action_show act);
  let st5, act = activate_cyclic st4 "c" in
  line "activate_cyclic.c" (state_show st5 ^ " " ^ action_show act);
  let st6, act = close_tab_by_id st "b" in
  line "close_by_id.b" (state_show st6 ^ " " ^ action_show act);
  let st7, act = close_tab_by_id st "a" in
  line "close_by_id.active" (state_show st7 ^ " " ^ action_show act);
  let st8, act = close_tab_by_id st "z" in
  line "close_by_id.missing" (state_show st8 ^ " " ^ action_show act);
  let st9, act = close_tab_by_id (create_tabs [ mk "a" ] "a") "a" in
  line "close_by_id.only" (state_show st9 ^ " " ^ action_show act)

let () =
  let mk id = make_tab id in
  let tabs =
    [
      mk "a";
      make_tab ~unread:Activity "b";
      mk "c";
      make_tab ~unread:Error_unread "d";
    ]
  in
  let st = create_tabs tabs "a" in
  let step label st key =
    let st2, act = step_tabs st key in
    line label (state_show st2 ^ " " ^ action_show act);
    st2
  in
  let st = step "step.ctrl_tab1" st Ctrl_tab in
  let st = step "step.ctrl_tab2" st Ctrl_tab in
  let st = step "step.ctrl_tab3" st Ctrl_tab in
  let st = step "step.ctrl_tab4" st Ctrl_tab in
  let st = step "step.ctrl_shift_tab" st Ctrl_shift_tab in
  let st = step "step.alt_down" st Alt_down in
  let st = step "step.alt_up" st Alt_up in
  let st = step "step.alt_shift_down" st Alt_shift_down in
  let st = step "step.alt_shift_up" st Alt_shift_up in
  let st = step "step.digit1" st (Leader_digit 1) in
  let st = step "step.digit3" st (Leader_digit 3) in
  let st = step "step.digit0" st (Leader_digit 0) in
  let st = step "step.digit10" st (Leader_digit 10) in
  let st = step "step.digitneg" st (Leader_digit (-2)) in
  let st = step "step.ctrl_i_fwd" st Ctrl_i in
  let st = step "step.leader_w" st Leader_w in
  let st = step "step.ctrl_shift_t" st Ctrl_shift_t in
  let st = step "step.ctrl_shift_t_empty" st Ctrl_shift_t in
  let st = step "step.leader_b" st Leader_b in
  let st = step "step.escape" st Escape in
  let st = step "step.ctrl_c" st Ctrl_c in
  let _ = step "step.other" st Other_key in
  let empty_st = create_tabs [] "" in
  let _ = step "step.empty.ctrl_tab" empty_st Ctrl_tab in
  let _ = step "step.empty.leader_w" empty_st Leader_w in
  let _ = step "step.empty.digit1" empty_st (Leader_digit 1) in
  let no_unread = create_tabs [ mk "a"; mk "b" ] "a" in
  let _ = step "step.no_unread.alt_shift_down" no_unread Alt_shift_down in
  let missing_active = create_tabs [ mk "a"; mk "b" ] "z" in
  let _ = step "step.missing_active.ctrl_tab" missing_active Ctrl_tab in
  let _ =
    step "step.missing_active.ctrl_shift_tab" missing_active Ctrl_shift_tab
  in
  let _ = step "step.missing_active.leader_w" missing_active Leader_w in
  ()

(* --- tabs JSON storage --- *)

let tabs_json_show tabs = tabs_show tabs

let () =
  line "tabs_of_json.none" (tabs_json_show (tabs_of_json None));
  let parse s =
    match Json.parse s with Ok j -> Some j | Error _ -> None
  in
  line "tabs_of_json.array"
    (tabs_json_show
       (tabs_of_json
          (parse
             "[{\"sessionID\":\"s1\",\"title\":\"One\"},{\"sessionID\":\"s2\"},{\"sessionID\":\"\"},{\"title\":\"NoId\"},{\"sessionID\":42},{\"sessionID\":\"s1\",\"title\":\"Dup\"},\"junk\",{\"sessionID\":\"s3\",\"title\":7}]")));
  line "tabs_of_json.object"
    (tabs_json_show (tabs_of_json (parse "{\"a\":1}")));
  line "tabs_of_json.empty_array"
    (tabs_json_show (tabs_of_json (parse "[]")))

let temp_path name =
  Filename.concat (Filename.get_temp_dir_name ()) name

let write_file path content =
  let ch = open_out_bin path in
  output_string ch content;
  close_out ch

let read_file path =
  try
    let ch = open_in_bin path in
    let text = really_input_string ch (in_channel_length ch) in
    close_in ch;
    text
  with _ -> "<missing>"

let () =
  let path = temp_path "tsb_tabs_probe.json" in
  (try Sys.remove path with _ -> ());
  line "load.missing"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/proj" ()));
  write_file path "not json";
  line "load.invalid"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/proj" ()));
  write_file path
    "[{\"sessionID\":\"l1\",\"title\":\"Legacy\"},{\"sessionID\":\"l2\"}]";
  line "load.legacy_array"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/proj" ()));
  write_file path "{\"tabs\":[{\"sessionID\":\"t1\"}]}";
  line "load.legacy_tabs"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/proj" ()));
  write_file path
    "{\"global\":[{\"sessionID\":\"g1\"}],\"cwd\":{\"/proj\":{\"tabs\":[{\"sessionID\":\"c1\"}]}}}";
  line "load.global_array_cwd"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/proj" ()));
  line "load.global_array_global"
    (tabs_json_show
       (load_stored_tabs ~path ~scope:"global" ~directory:"/proj" ()));
  write_file path
    "{\"global\":{\"tabs\":[{\"sessionID\":\"g1\",\"title\":\"G\"}],\"unread\":{}},\"cwd\":{\"/proj\":{\"tabs\":[{\"sessionID\":\"c1\"},{\"sessionID\":\"c2\",\"title\":\"C2\"}],\"unread\":{}},\"/other\":{\"tabs\":[{\"sessionID\":\"o1\"}],\"unread\":{}}}}";
  line "load.cwd"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/proj" ()));
  line "load.cwd_other"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/other" ()));
  line "load.cwd_missing_dir"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/nope" ()));
  line "load.global_entry"
    (tabs_json_show
       (load_stored_tabs ~path ~scope:"global" ~directory:"/proj" ()));
  write_file path
    "{\"tabs\":[],\"cwd\":{\"/proj\":{\"tabs\":[{\"sessionID\":\"c9\"}]}}}";
  line "load.empty_legacy_falls_through"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/proj" ()));
  write_file path "{}";
  line "load.empty_obj"
    (tabs_json_show (load_stored_tabs ~path ~directory:"/proj" ()));
  (try Sys.remove path with _ -> ())

let () =
  let path = temp_path "tsb_tabs_save.json" in
  (try Sys.remove path with _ -> ());
  let tabs =
    [
      make_tab ~title:"One" "s1";
      make_tab "s2";
      make_tab ~draft:true "draft1";
      make_tab ~title:"Dup" "s1";
    ]
  in
  save_stored_tabs ~path ~directory:"/proj" tabs;
  line "save.fresh_cwd" (esc (read_file path));
  save_stored_tabs ~path ~scope:"global" ~directory:"/proj"
    [ make_tab ~title:"G" "g1" ];
  line "save.then_global" (esc (read_file path));
  save_stored_tabs ~path ~directory:"/other" [ make_tab "o1" ];
  line "save.then_other_cwd" (esc (read_file path));
  write_file path "garbage";
  save_stored_tabs ~path ~directory:"/proj" [ make_tab "x1" ];
  line "save.over_garbage" (esc (read_file path));
  write_file path
    "{\"global\":{\"tabs\":[{\"sessionID\":\"keep\"}],\"unread\":{\"a\":1}},\"extra\":true}";
  save_stored_tabs ~path ~directory:"/proj" [ make_tab "y1" ];
  line "save.keeps_global_drops_extra" (esc (read_file path));
  let nested = temp_path "tsb_nested_dir/a/b/tabs.json" in
  save_stored_tabs ~path:nested ~directory:"/proj" [ make_tab "n1" ];
  line "save.nested" (esc (read_file nested));
  (try Sys.remove path with _ -> ());
  (try Sys.remove nested with _ -> ())

let () =
  let path = temp_path "tsb_onboarding.json" in
  (try Sys.remove path with _ -> ());
  line "onboarding.missing" (b (onboarding_dismissed ~path ()));
  write_file path "{\"dismissed\":true}";
  line "onboarding.true" (b (onboarding_dismissed ~path ()));
  write_file path "{\"dismissed\":false}";
  line "onboarding.false" (b (onboarding_dismissed ~path ()));
  write_file path "{}";
  line "onboarding.empty" (b (onboarding_dismissed ~path ()));
  write_file path "{\"dismissed\":\"true\"}";
  line "onboarding.string" (b (onboarding_dismissed ~path ()));
  dismiss_onboarding ~path ();
  line "onboarding.after_dismiss" (esc (read_file path));
  line "onboarding.after_dismiss_read" (b (onboarding_dismissed ~path ()));
  (try Sys.remove path with _ -> ());
  let vpath = temp_path "tsb_view.json" in
  (try Sys.remove vpath with _ -> ());
  line "view.missing" (b (load_sidebar_open ~path:vpath "p"));
  write_file vpath "{\"open\":false}";
  line "view.false" (b (load_sidebar_open ~path:vpath "p"));
  write_file vpath "{\"open\":true}";
  line "view.true" (b (load_sidebar_open ~path:vpath "p"));
  write_file vpath "{}";
  line "view.empty" (b (load_sidebar_open ~path:vpath "p"));
  save_sidebar_open ~path:vpath "p" false;
  line "view.after_save_false" (esc (read_file vpath));
  save_mcp_open ~path:vpath true;
  line "view.mcp_save" (esc (read_file vpath));
  line "view.mcp_load" (b (load_mcp_open ~path:vpath ()));
  save_todo_open ~path:vpath false;
  line "view.todo_save" (esc (read_file vpath));
  line "view.todo_load" (b (load_todo_open ~path:vpath ()));
  (try Sys.remove vpath with _ -> ())

(* env-derived paths *)

let () =
  Unix.putenv "HOME" "/home/tsbtester";
  Unix.putenv "XDG_STATE_HOME" "";
  Unix.putenv "XDG_DATA_HOME" "";
  Unix.putenv "OPENCODE_TEST_HOME" "";
  line "path.tabs.default" (tabs_file_path ());
  line "path.onboarding.default" (onboarding_file_path ());
  line "path.view.default" (sidebar_view_path "opencode.sidebar.mcp");
  Unix.putenv "XDG_STATE_HOME" "/xdg/state";
  line "path.tabs.xdg" (tabs_file_path ());
  Unix.putenv "XDG_STATE_HOME" "";
  Unix.putenv "HOME" "/home/tsbtester/";
  line "path.tabs.home_slash" (tabs_file_path ());
  Unix.putenv "HOME" "/home/tsbtester";
  Unix.putenv "OPENCODE_TEST_HOME" "/elsewhere";
  line "path.tabs.test_home" (tabs_file_path ());
  Unix.putenv "OPENCODE_TEST_HOME" ""

(* --- render_tabs (vertical) --- *)

let () =
  let tabs =
    [
      make_tab ~title:"First" ~detail:"proj" "ses_1";
      make_tab ~title:"Second" ~detail:"proj ⎇ feat" ~unread:Activity
        "ses_2";
      make_tab "ses_3";
    ]
  in
  let st = create_tabs ~color_enabled:false tabs "ses_1" in
  show_lines "render_tabs.42x12" (render_tabs ~height:12 st);
  show_lines "render_tabs.42x12.color"
    (render_tabs ~height:12 (create_tabs tabs "ses_1"));
  show_lines "render_tabs.42x3" (render_tabs ~height:3 st);
  show_lines "render_tabs.42x1" (render_tabs ~height:1 st);
  show_lines "render_tabs.hovered"
    (render_tabs ~hovered:"ses_2" ~height:12 st);
  show_lines "render_tabs.hovered.color"
    (render_tabs ~hovered:"ses_2" ~height:12 (create_tabs tabs "ses_1"));
  show_lines "render_tabs.20x8" (render_tabs ~width:20 ~height:8 st);
  show_lines "render_tabs.12x8" (render_tabs ~width:12 ~height:8 st);
  show_lines "render_tabs.11x8" (render_tabs ~width:11 ~height:8 st);
  show_lines "render_tabs.5x10" (render_tabs ~width:5 ~height:10 st);
  show_lines "render_tabs.6x6" (render_tabs ~width:6 ~height:6 st);
  show_lines "render_tabs.1x4" (render_tabs ~width:1 ~height:4 st);
  show_lines "render_tabs.0x0" (render_tabs ~width:0 ~height:0 st);
  let busy_tabs =
    [
      make_tab ~title:"Busy" ~busy:true "b1";
      make_tab ~title:"Perm" ~attention:Attention_permission "b2";
      make_tab ~title:"Quest" ~attention:Attention_question "b3";
      make_tab ~title:"Err" ~unread:Error_unread "b4";
      make_tab ~draft:true "b5";
    ]
  in
  let bst = create_tabs ~color_enabled:false busy_tabs "b1" in
  show_lines "render_tabs.markers.frame0" (render_tabs ~height:16 bst);
  show_lines "render_tabs.markers.frame3"
    (render_tabs ~frame:3 ~height:16 bst);
  show_lines "render_tabs.markers.compact"
    (render_tabs ~width:8 ~height:10 bst);
  let many =
    List.init 12 (fun n ->
        make_tab ~title:("Tab " ^ i (n + 1)) ~detail:"d" ("t" ^ i n))
  in
  let mst = create_tabs ~color_enabled:false many "t0" in
  show_lines "render_tabs.many12" (render_tabs ~height:14 mst);
  let hundred =
    List.init 100 (fun n -> make_tab ("h" ^ i n))
  in
  show_lines "render_tabs.hundred_head"
    (render_tabs ~height:5 (create_tabs ~color_enabled:false hundred "h0"));
  let long_tabs =
    [
      make_tab
        ~title:"A very long tab title that exceeds the rail width"
        ~detail:"a very long project detail string here" "l1";
    ]
  in
  show_lines "render_tabs.long"
    (render_tabs ~height:4
       (create_tabs ~color_enabled:false long_tabs "l1"));
  show_lines "render_tabs.long_hovered"
    (render_tabs ~hovered:"l1" ~height:4
       (create_tabs ~color_enabled:false long_tabs "l1"));
  show_lines "render_tabs.empty"
    (render_tabs ~height:5 (create_tabs ~color_enabled:false [] ""));
  show_lines "render_tabs.empty_compact"
    (render_tabs ~width:5 ~height:5
       (create_tabs ~color_enabled:false [] ""))

(* --- marquee --- *)

let () =
  List.iter
    (fun (name, title, w) ->
      line ("marquee_overflows." ^ name)
        (b (marquee_overflows title w));
      line ("marquee_cycle." ^ name) (i (marquee_cycle_width title)))
    [
      ("short", "abc", 10); ("exact", "abcde", 5); ("over", "abcdef", 5);
      ("empty", "", 5); ("cjk", "中文标题", 6); ("emoji", "😀😀😀", 4);
    ];
  line "marquee_gap" (esc marquee_gap);
  List.iter
    (fun (name, title, w, off) ->
      line ("marquee." ^ name) (esc (marquee_text title w off)))
    [
      ("fits", "abc", 10, 5);
      ("off0", "abcdefghij", 5, 0);
      ("offneg", "abcdefghij", 5, -3);
      ("off1", "abcdefghij", 5, 1);
      ("off3", "abcdefghij", 5, 3);
      ("off_cycle_minus1", "abcdefghij", 5, 12);
      ("off_cycle", "abcdefghij", 5, 13);
      ("off_cycle2", "abcdefghij", 5, 15);
      ("off_big", "abcdefghij", 5, 100);
      ("w0", "abcdefghij", 0, 3);
      ("wneg", "abcdefghij", -2, 3);
      ("w1", "abcdefghij", 1, 4);
      ("cjk", "中文标题中文", 6, 3);
      ("cjk_off1", "中文标题中文", 6, 1);
      ("emoji", "😀😀😀😀", 4, 2);
      ("empty", "", 5, 3);
      ("gap_zone", "abcdefghij", 5, 10);
      ("gap_zone2", "abcdefghij", 5, 11);
    ]

(* --- horizontal layout / hit tests --- *)

let layout_show l =
  Printf.sprintf "start=%d count=%d cell=%d before_w=%d after=%d markers=%d"
    l.hl_start l.hl_count l.hl_cell_width l.hl_before_width l.hl_after
    l.hl_markers

let () =
  let mk_tabs n active_idx =
    let tabs = List.init n (fun k -> make_tab ("t" ^ i k)) in
    create_tabs tabs ("t" ^ i active_idx)
  in
  List.iter
    (fun (name, w, n, act) ->
      line ("hlayout." ^ name)
        (layout_show (horizontal_layout ~width:w (mk_tabs n act))))
    [
      ("w80n3", 80, 3, 0); ("w80n8", 80, 8, 0); ("w80n20", 80, 20, 0);
      ("w80n20mid", 80, 20, 10); ("w80n20end", 80, 20, 19);
      ("w40n10", 40, 10, 5); ("w20n5", 20, 5, 2); ("w10n3", 10, 3, 1);
      ("w5n3", 5, 3, 0); ("w1n2", 1, 2, 0); ("w80n0", 80, 0, 0);
      ("w80n1", 80, 1, 0); ("w30n7", 30, 7, 6); ("w100n30", 100, 30, 15);
      ("w24n4", 24, 4, 3); ("w200n50", 200, 50, 25);
    ];
  let st_missing = create_tabs (List.init 5 (fun k -> make_tab ("t" ^ i k))) "z" in
  line "hlayout.missing_active"
    (layout_show (horizontal_layout ~width:40 st_missing));
  let st = mk_tabs 20 10 in
  List.iter
    (fun x ->
      line (Printf.sprintf "tab_at_h.x%d" x)
        (match tab_at_horizontal ~width:80 st x with
         | Some (idx, tab, close_x) ->
             Printf.sprintf "%d:%s:close=%d" idx tab.session_id close_x
         | None -> "-"))
    [ -1; 0; 1; 3; 4; 5; 10; 20; 40; 60; 79; 80; 200 ];
  let st3 = mk_tabs 3 0 in
  List.iter
    (fun x ->
      line (Printf.sprintf "tab_at_h3.x%d" x)
        (match tab_at_horizontal ~width:80 st3 x with
         | Some (idx, tab, close_x) ->
             Printf.sprintf "%d:%s:close=%d" idx tab.session_id close_x
         | None -> "-"))
    [ 0; 10; 31; 32; 63; 64; 95; 96; 97; 100 ];
  List.iter
    (fun x ->
      line (Printf.sprintf "add_at_h.x%d" x)
        (b (add_at_horizontal ~width:80 st3 x)))
    [ 0; 95; 96; 97; 98; 99; 100 ];
  let st_draft =
    create_tabs [ make_tab "a"; make_tab ~draft:true "d" ] "a"
  in
  List.iter
    (fun x ->
      line (Printf.sprintf "add_at_h_draft.x%d" x)
        (b (add_at_horizontal ~width:80 st_draft x)))
    [ 63; 64; 65; 66; 67 ];
  List.iter
    (fun (w, y) ->
      line (Printf.sprintf "tab_at_v.w%d.y%d" w y)
        (match tab_at_vertical ~width:w st3 y with
         | Some (idx, tab) -> Printf.sprintf "%d:%s" idx tab.session_id
         | None -> "-"))
    [
      (42, 0); (42, 1); (42, 2); (42, 3); (42, 4); (42, 5); (42, 6);
      (42, 7); (42, 8); (42, 9); (42, -1); (5, 0); (5, 2); (5, 3);
      (5, 4); (5, 5); (5, 6); (5, 7); (11, 3); (12, 1); (12, 3);
    ]

(* --- render_tabs_horizontal --- *)

let () =
  let tabs =
    [
      make_tab ~title:"First" "ses_1";
      make_tab ~title:"Second tab" ~unread:Activity "ses_2";
      make_tab "ses_3";
    ]
  in
  let st = create_tabs ~color_enabled:false tabs "ses_1" in
  line "render_h.basic" (esc (render_tabs_horizontal ~width:80 st));
  line "render_h.basic.color"
    (esc (render_tabs_horizontal ~width:80 (create_tabs tabs "ses_1")));
  line "render_h.hovered"
    (esc (render_tabs_horizontal ~hovered:"ses_2" ~width:80 st));
  line "render_h.w40" (esc (render_tabs_horizontal ~width:40 st));
  line "render_h.w10" (esc (render_tabs_horizontal ~width:10 st));
  line "render_h.w1" (esc (render_tabs_horizontal ~width:1 st));
  line "render_h.empty"
    (esc
       (render_tabs_horizontal ~width:80
          (create_tabs ~color_enabled:false [] "")));
  let many =
    List.init 20 (fun n ->
        make_tab ~title:("Tab number " ^ i (n + 1)) ("t" ^ i n))
  in
  let mst = create_tabs ~color_enabled:false many "t10" in
  line "render_h.overflow" (esc (render_tabs_horizontal ~width:80 mst));
  line "render_h.overflow.color"
    (esc (render_tabs_horizontal ~width:80 (create_tabs many "t10")));
  line "render_h.overflow_end"
    (esc
       (render_tabs_horizontal ~width:80
          (create_tabs ~color_enabled:false many "t19")));
  line "render_h.overflow_start"
    (esc
       (render_tabs_horizontal ~width:80
          (create_tabs ~color_enabled:false many "t0")));
  let long_tabs =
    [
      make_tab ~title:"A very long hovered tab title here" "l1";
      make_tab ~title:"Short" "l2";
    ]
  in
  let lst = create_tabs ~color_enabled:false long_tabs "l1" in
  line "render_h.marquee0"
    (esc (render_tabs_horizontal ~hovered:"l1" ~width:40 lst));
  line "render_h.marquee3"
    (esc
       (render_tabs_horizontal ~hovered:"l1" ~marquee_offset:3 ~width:40
          lst));
  line "render_h.marquee7"
    (esc
       (render_tabs_horizontal ~hovered:"l1" ~marquee_offset:7 ~width:40
          lst));
  line "render_h.not_hovered_long"
    (esc (render_tabs_horizontal ~width:40 lst));
  let draft_tabs = [ make_tab ~title:"Real" "r1"; make_tab ~draft:true "d1" ] in
  line "render_h.draft"
    (esc
       (render_tabs_horizontal ~width:80
          (create_tabs ~color_enabled:false draft_tabs "r1")));
  let busy_tabs =
    [
      make_tab ~title:"Busy" ~busy:true "b1";
      make_tab ~title:"Perm" ~attention:Attention_permission "b2";
    ]
  in
  line "render_h.busy_frame2"
    (esc
       (render_tabs_horizontal ~frame:2 ~width:80
          (create_tabs ~color_enabled:false busy_tabs "b1")));
  line "hover_marquee.none"
    (b (hover_marquee_active ~width:40 lst None));
  line "hover_marquee.long"
    (b (hover_marquee_active ~width:40 lst (Some "l1")));
  line "hover_marquee.short"
    (b (hover_marquee_active ~width:40 lst (Some "l2")));
  line "hover_marquee.missing"
    (b (hover_marquee_active ~width:40 lst (Some "zz")));
  line "hover_marquee.wide"
    (b (hover_marquee_active ~width:200 lst (Some "l1")))

(* --- step_sidebar --- *)

let () =
  let s = create_sidebar () in
  let s1 = step_sidebar ~total_width:200 ~tabs_width:42 s Leader_b in
  line "step_sidebar.toggle_off" (b s1.visible);
  let s2 = step_sidebar ~total_width:200 ~tabs_width:42 s1 Leader_b in
  line "step_sidebar.toggle_on" (b s2.visible);
  List.iter
    (fun (name, total, tw, key) ->
      let r = step_sidebar ~total_width:total ~tabs_width:tw s key in
      line ("step_sidebar." ^ name) (b r.visible))
    [
      ("esc_120", 162, 42, Escape);
      ("esc_121", 163, 42, Escape);
      ("esc_119", 161, 42, Escape);
      ("ctrlc_120", 162, 42, Ctrl_c);
      ("esc_wide", 300, 42, Escape);
      ("other", 100, 42, Other_key);
      ("ctrl_tab", 100, 42, Ctrl_tab);
    ];
  let invis = create_sidebar ~visible:false () in
  let r = step_sidebar ~total_width:100 ~tabs_width:42 invis Escape in
  line "step_sidebar.esc_invisible" (b r.visible)

(* --- composer --- *)

let composer_show c =
  "open=" ^ b c.open_ ^ " reg="
  ^ String.concat "," (List.map composer_tab_label c.registered)
  ^ " active=" ^ composer_tab_label c.active_tab ^ " chosen="
  ^ b c.chosen ^ " selected=" ^ i c.selected

let composer_action_show = function
  | Composer_continue -> "continue"
  | Close_composer -> "close"
  | Select_entry (id, idx) ->
      "select:" ^ composer_tab_label id ^ ":" ^ i idx
  | Interrupt_entry (id, idx) ->
      "interrupt:" ^ composer_tab_label id ^ ":" ^ i idx

let () =
  List.iter
    (fun (name, id) -> line ("composer_label." ^ name) (composer_tab_label id))
    [
      ("subagents", Subagents); ("shell", Shell); ("scripts", Scripts);
      ("terminals", Terminals);
    ];
  line "composer_order"
    (String.concat "," (List.map composer_tab_label composer_tab_order));
  List.iter
    (fun (name, sc, sa, sh) ->
      line ("busy_tab." ^ name)
        (composer_tab_label (busy_tab ~scripts:sc ~subagents:sa ~shells:sh)))
    [
      ("all", 1, 2, 1); ("scripts", 1, 0, 1); ("shell", 0, 0, 1);
      ("none", 0, 0, 0); ("sub_only", 0, 3, 0); ("neg", -1, 0, -2);
    ];
  List.iter
    (fun (name, id) -> line ("composer_empty." ^ name) (esc (composer_empty_text id)))
    [
      ("subagents", Subagents); ("shell", Shell); ("scripts", Scripts);
      ("terminals", Terminals);
    ];
  let c0 = create_composer () in
  line "composer.default" (composer_show c0);
  let c1 =
    create_composer ~open_:true
      ~registered:[ Shell; Subagents; Scripts; Shell ]
      ~entries:
        [
          (Subagents, [ "explore: find files"; "review: check code" ]);
          (Shell, [ "ls -la" ]);
        ]
      ~color_enabled:false ()
  in
  line "composer.c1" (composer_show c1);
  line "composer.c1.entries" (String.concat ";" (composer_entries c1));
  let c2 = create_composer ~registered:[] () in
  line "composer.empty_registered" (composer_show c2);
  let c3 =
    create_composer ~registered:[ Terminals; Scripts ]
      ~default_tab:Shell ()
  in
  line "composer.bad_default" (composer_show c3);
  let c4 =
    create_composer ~registered:[ Terminals; Scripts ]
      ~default_tab:Scripts ()
  in
  line "composer.good_default" (composer_show c4);
  let hints_show c =
    String.concat ";"
      (List.map (fun (l, s) -> l ^ "=" ^ s) (composer_hints c))
  in
  line "hints.sub_entries" (hints_show c1);
  let c_shell, _ = step_composer c1 Right in
  line "hints.shell_entries" (hints_show c_shell);
  let c_scripts, _ = step_composer c_shell Right in
  line "hints.scripts_empty" (hints_show c_scripts);
  let c_empty_sub =
    create_composer ~open_:true ~color_enabled:false ()
  in
  line "hints.sub_empty" (hints_show c_empty_sub);
  let c_term =
    create_composer ~open_:true ~registered:[ Terminals ]
      ~entries:[ (Terminals, [ "tty1" ]) ] ()
  in
  line "hints.terminals" (hints_show c_term);
  let c_scripts_e =
    create_composer ~open_:true ~registered:[ Scripts ]
      ~entries:[ (Scripts, [ "build.sh" ]) ] ()
  in
  line "hints.scripts_entries" (hints_show c_scripts_e);
  let c_shell_e =
    create_composer ~open_:true ~registered:[ Shell ]
      ~entries:[ (Shell, []) ] ()
  in
  line "hints.shell_empty" (hints_show c_shell_e)

let () =
  let c1 =
    create_composer ~open_:true
      ~registered:[ Subagents; Shell; Scripts ]
      ~entries:
        [
          (Subagents, [ "e1"; "e2"; "e3" ]);
          (Shell, [ "s1" ]);
          (Scripts, []);
        ]
      ~color_enabled:false ()
  in
  let step label c key =
    let c2, act = step_composer c key in
    line label (composer_show c2 ^ " " ^ composer_action_show act);
    c2
  in
  let c = step "cstep.down" c1 Down in
  let c = step "cstep.down2" c Down in
  let c = step "cstep.down_clamp" c Down in
  let c = step "cstep.up" c Up in
  let c = step "cstep.return" c Return in
  let c = step "cstep.ctrl_d" c Ctrl_d in
  let c = step "cstep.right" c Right in
  let c = step "cstep.down_shell" c Down in
  let c = step "cstep.right_scripts" c Right in
  let c = step "cstep.return_empty" c Return in
  let c = step "cstep.ctrl_d_empty" c Ctrl_d in
  let c = step "cstep.right_wrap" c Right in
  let c = step "cstep.left_wrap" c Left in
  let c = step "cstep.other" c Other_composer_key in
  let c = step "cstep.escape" c Composer_escape in
  let _ = step "cstep.closed_right" c Right in
  let closed = create_composer () in
  let _ = step "cstep.closed_escape" closed Composer_escape in
  let single =
    create_composer ~open_:true ~registered:[ Shell ]
      ~entries:[ (Shell, [ "x" ]) ] ()
  in
  let _ = step "cstep.single_right" single Right in
  let _ = step "cstep.single_left" single Left in
  let _ = step "cstep.ctrl_c" c1 Composer_ctrl_c in
  ()

let () =
  let c1 =
    create_composer ~open_:true
      ~registered:[ Shell; Subagents; Scripts ]
      ~entries:
        [
          (Subagents, [ "explore: find files"; "review: check" ]);
          (Shell, [ "ls -la" ]);
        ]
      ~color_enabled:false ()
  in
  show_lines "render_composer.w60" (render_composer ~width:60 c1);
  show_lines "render_composer.w60.color"
    (render_composer ~width:60
       (create_composer ~open_:true
          ~registered:[ Shell; Subagents; Scripts ]
          ~entries:
            [
              (Subagents, [ "explore: find files"; "review: check" ]);
              (Shell, [ "ls -la" ]);
            ]
          ()));
  show_lines "render_composer.w20" (render_composer ~width:20 c1);
  show_lines "render_composer.w5" (render_composer ~width:5 c1);
  show_lines "render_composer.w1" (render_composer ~width:1 c1);
  show_lines "render_composer.w0" (render_composer ~width:0 c1);
  let c_sel, _ = step_composer c1 Down in
  show_lines "render_composer.selected" (render_composer ~width:60 c_sel);
  let c_shell, _ = step_composer c1 Right in
  show_lines "render_composer.shell" (render_composer ~width:60 c_shell);
  let c_scripts, _ = step_composer c_shell Right in
  show_lines "render_composer.scripts_empty"
    (render_composer ~width:60 c_scripts);
  let c_empty = create_composer ~open_:true ~color_enabled:false () in
  show_lines "render_composer.empty_default"
    (render_composer ~width:60 c_empty);
  let c_closed = create_composer ~color_enabled:false () in
  show_lines "render_composer.closed" (render_composer ~width:60 c_closed);
  let c_long =
    create_composer ~open_:true ~registered:[ Subagents ]
      ~entries:
        [
          ( Subagents,
            [ "a very long entry text that will be truncated here" ] );
        ]
      ~color_enabled:false ()
  in
  show_lines "render_composer.long_entry"
    (render_composer ~width:30 c_long);
  let c_term =
    create_composer ~open_:true ~registered:[ Terminals ]
      ~entries:[ (Terminals, [ "tty1"; "tty2" ]) ] ~color_enabled:false ()
  in
  show_lines "render_composer.terminals" (render_composer ~width:50 c_term)

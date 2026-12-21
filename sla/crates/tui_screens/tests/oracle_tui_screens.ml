(* Oracle for tui_screens: compiles the real lib/tui_screens.ml
   + lib/json.ml + lib/tui_theme.ml + lib/tui_util.ml +
   lib/qr.ml + lib/tui_keybind.ml verbatim against the
   scripted dependency faces in oracle_src/ (Tui, Tui_dialog,
   Tui_dialogs, Worktree, Tui_feature, Stats_debug).
   Mirrors tui_screens_harness.sla case for case. *)

module S = Tui_screens

let esc s =
  let b = Buffer.create (String.length s * 2) in
  String.iter
    (fun c ->
      match c with
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\r' -> Buffer.add_string b "\\r"
      | '\t' -> Buffer.add_string b "\\t"
      | c when Char.code c < 32 || Char.code c > 126 ->
          Buffer.add_string b (Printf.sprintf "\\x%02x" (Char.code c))
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

let p tag value = Printf.printf "%s|%s\n" tag (esc value)
let pi tag value = Printf.printf "%s|%d\n" tag value
let pb tag value = Printf.printf "%s|%d\n" tag (if value then 1 else 0)
let pf tag value =
  Printf.printf "%s|%Ld\n" tag (Int64.bits_of_float value)
let po tag = function
  | Some value -> p tag value
  | None -> Printf.printf "%s|-\n" tag
let poi tag = function
  | Some value -> pi tag value
  | None -> Printf.printf "%s|-\n" tag

let pls tag xs =
  pi (tag ^ "#") (List.length xs);
  List.iteri (fun i x -> p (Printf.sprintf "%s[%d]" tag i) x) xs

let ppairs tag xs =
  pi (tag ^ "#") (List.length xs);
  List.iteri
    (fun i (a, b) -> p (Printf.sprintf "%s[%d]" tag i) (a ^ "=" ^ b))
    xs

let pcolor tag (c : Tui_theme.color) =
  Printf.printf "%s|%d,%d,%d,%d\n" tag c.r c.g c.b c.a

let ptheme tag (t : Tui_theme.t) =
  pcolor (tag ^ ".text_base") t.text_base;
  pcolor (tag ^ ".text_muted") t.text_muted;
  pcolor (tag ^ ".bg_raised_high") t.background_raised_high;
  pcolor (tag ^ ".fb_info") t.text_feedback_info.base;
  pcolor (tag ^ ".fb_success") t.text_feedback_success.base;
  pcolor (tag ^ ".fb_warning") t.text_feedback_warning.base;
  pcolor (tag ^ ".fb_error") t.text_feedback_error.base

let pitem tag (item : Tui_dialog.item) =
  p (tag ^ ".value") item.value;
  p (tag ^ ".title") item.title;
  po (tag ^ ".description") item.description;
  po (tag ^ ".search_description") item.search_description;
  po (tag ^ ".footer") item.footer;
  po (tag ^ ".search_footer") item.search_footer;
  po (tag ^ ".category") item.category;
  p (tag ^ ".search_text") item.search_text;
  pb (tag ^ ".current") item.current;
  pb (tag ^ ".disabled") item.disabled;
  pb (tag ^ ".suggested") item.suggested;
  pb (tag ^ ".footer_danger") item.footer_danger;
  pb (tag ^ ".footer_selected_only") item.footer_selected_only;
  pls (tag ^ ".details") item.details;
  po (tag ^ ".detail") item.detail;
  po (tag ^ ".gutter") item.gutter;
  pb (tag ^ ".footer_warning") item.footer_warning;
  (match item.row_bg with
   | Some c -> pcolor (tag ^ ".row_bg") c
   | None -> Printf.printf "%s.row_bg|-\n" tag);
  match item.row_fg with
  | Some c -> pcolor (tag ^ ".row_fg") c
  | None -> Printf.printf "%s.row_fg|-\n" tag

let pkind = function
  | Tui_dialog.Commands -> "commands"
  | Tui_dialog.Model -> "model"
  | Tui_dialog.Agent -> "agent"
  | Tui_dialog.Sessions -> "sessions"

let psize = function
  | Tui_dialog.Medium -> "medium"
  | Tui_dialog.Large -> "large"
  | Tui_dialog.Xlarge -> "xlarge"

let pdialog tag (d : Tui_dialog.state) =
  p (tag ^ ".kind") (pkind d.kind);
  p (tag ^ ".title") d.title;
  p (tag ^ ".title_placeholder") d.title_placeholder;
  pi (tag ^ ".options#") (List.length d.options);
  List.iteri
    (fun i item -> pitem (Printf.sprintf "%s.options[%d]" tag i) item)
    d.options;
  p (tag ^ ".filter") d.filter;
  pi (tag ^ ".selected") d.selected;
  po (tag ^ ".current") d.current;
  pb (tag ^ ".flat") d.flat;
  pf (tag ^ ".filter_threshold") d.filter_threshold;
  p (tag ^ ".size") (psize d.size);
  ppairs (tag ^ ".footer_actions") d.footer_actions;
  pi (tag ^ ".footer_secondary") d.footer_secondary;
  pb (tag ^ ".navigated") d.navigated;
  pi (tag ^ ".scroll_offset") d.scroll_offset;
  pb (tag ^ ".scroll_reveal") d.scroll_reveal;
  po (tag ^ ".description") d.description;
  pb (tag ^ ".search_in_title") d.search_in_title;
  pb (tag ^ ".render_filter") d.render_filter;
  po (tag ^ ".empty_view") d.empty_view;
  po (tag ^ ".no_match_view") d.no_match_view;
  pb (tag ^ ".empty_error") d.empty_error;
  pb (tag ^ ".skip_filter") d.skip_filter;
  pls (tag ^ ".buttons") d.buttons;
  po (tag ^ ".footer_text") d.footer_text;
  pb (tag ^ ".hide_list") d.hide_list;
  pb (tag ^ ".centered") d.centered;
  pb (tag ^ ".fit") d.fit;
  pb (tag ^ ".new_designs") d.new_designs;
  ptheme (tag ^ ".theme") d.theme;
  pb (tag ^ ".color_enabled") d.color_enabled

let ppanel tag (panel : Tui_dialogs.panel) =
  p (tag ^ ".title") panel.title;
  p (tag ^ ".close_label") panel.close_label;
  pls (tag ^ ".lines") panel.lines;
  pi (tag ^ ".muted_lines#") (List.length panel.muted_lines);
  List.iteri
    (fun i n -> pi (Printf.sprintf "%s.muted_lines[%d]" tag i) n)
    panel.muted_lines;
  ppairs (tag ^ ".footer_actions") panel.footer_actions;
  pi (tag ^ ".footer_secondary") panel.footer_secondary;
  p (tag ^ ".size") (psize panel.size);
  pb (tag ^ ".new_designs") panel.new_designs;
  ptheme (tag ^ ".theme") panel.theme;
  pb (tag ^ ".color_enabled") panel.color_enabled

let () =
  (* ---- shared text helpers ---- *)
  List.iteri
    (fun i path -> p (Printf.sprintf "basename[%d]" i) (S.basename path))
    [ ""; "/"; "//"; "a"; "a/"; "/a/b"; "/a/b/"; "a/b/c.txt"; "../x";
      "/home/user/project"; "no-slash"; "/a//b"; "trailing//" ];
  List.iter
    (fun (max_length, text) ->
      p
        (Printf.sprintf "truncate_locale[%d|%s]" max_length (esc text))
        (S.truncate_locale max_length text))
    [ (0, "hello"); (-1, "hello"); (1, "hello"); (2, "hello");
      (5, "hello"); (6, "hello"); (10, "hello world");
      (5, "héllo wörld"); (4, "日本語abc"); (3, "日本語");
      (0, ""); (5, ""); (7, "a…b…c…d"); (30, "short") ];
  List.iter
    (fun (max_length, text) ->
      p
        (Printf.sprintf "truncate_file_path[%d|%s]" max_length (esc text))
        (S.truncate_file_path max_length text))
    [ (0, "/a/b/c"); (-3, "/a/b/c"); (5, "/a/b/c"); (10, "/a/b/c/d/e");
      (20, "/home/user/projects/opencode/src/main.ml");
      (15, "relative/path/to/file.txt"); (8, "file.txt");
      (30, "C:\\Users\\dev\\project\\src\\main.ml");
      (12, "C:\\Users\\dev\\file.txt");
      (20, "\\\\server\\share\\dir\\file.txt");
      (25, "//server/share/dir/file.txt");
      (10, "/verylongsegment/another/file");
      (40, "/a/b/c"); (6, "/abcdef/ghijkl") ];
  List.iter
    (fun (width, text) ->
      pls
        (Printf.sprintf "wrap_words[%d|%s]" width (esc text))
        (S.wrap_words width text))
    [ (0, "hello world"); (-2, "hello"); (5, "hello world foo");
      (11, "hello world"); (1, "a b c"); (10, "");
      (10, "  spaced   out  words ");
      (8, "line one\nline two is longer\n\nfourth");
      (6, "supercalifragilistic expialidocious");
      (20, "the quick brown fox jumps over the lazy dog");
      (7, "日本語 の テキスト です");
      (4, "aaa bbb ccc ddd"); (100, "short");
      (9, "word\n\nword2 word3") ];
  List.iter
    (fun (max_height, offset, lines) ->
      let off, shown = S.scroll_window ~max_height ~offset lines in
      pi
        (Printf.sprintf "scroll_window[%d,%d].offset" max_height offset)
        off;
      pls
        (Printf.sprintf "scroll_window[%d,%d].lines" max_height offset)
        shown)
    [ (3, 0, [ "a"; "b"; "c"; "d"; "e" ]);
      (3, 1, [ "a"; "b"; "c"; "d"; "e" ]);
      (3, 10, [ "a"; "b"; "c"; "d"; "e" ]);
      (3, -5, [ "a"; "b"; "c"; "d"; "e" ]);
      (10, 0, [ "a"; "b" ]);
      (0, 0, [ "a"; "b" ]);
      (2, 0, []);
      (-1, 0, [ "a"; "b"; "c" ]) ];
  let keys =
    [ Tui_dialog.Up; Tui_dialog.Down; Tui_dialog.Char "k";
      Tui_dialog.Char "j"; Tui_dialog.Char "x"; Tui_dialog.Page_up;
      Tui_dialog.Page_down; Tui_dialog.Home; Tui_dialog.End;
      Tui_dialog.Enter; Tui_dialog.Escape; Tui_dialog.Left ]
  in
  List.iteri
    (fun ki key ->
      List.iter
        (fun (page, vim, offset, total, max_height) ->
          poi
            (Printf.sprintf "scroll_step[k%d,%d,%b,%d,%d,%d]" ki page vim
               offset total max_height)
            (S.scroll_step ~page ~vim_keys:vim offset total max_height key))
        [ (10, true, 5, 100, 20); (20, false, 5, 100, 20);
          (10, true, 0, 5, 20); (10, true, 95, 100, 20) ])
    keys
  ;
  (* ---- DialogOpen ---- *)
  pi "open_recent_limit" S.open_recent_limit;
  p "open_title" S.open_title;
  p "open_placeholder" S.open_placeholder;
  p "open_worktrees_placeholder" S.open_worktrees_placeholder;
  p "open_empty" S.open_empty;
  p "open_loading_worktrees" S.open_loading_worktrees;
  p "open_refreshing" S.open_refreshing;
  p "open_searching" S.open_searching;
  p "open_no_matching_worktrees" S.open_no_matching_worktrees;
  p "open_new_worktree_placeholder" S.open_new_worktree_placeholder;
  p "open_new_worktree_description" S.open_new_worktree_description;
  p "open_creating_worktree" S.open_creating_worktree;
  p "open_loading_worktrees_failed_title"
    S.open_loading_worktrees_failed_title;
  p "open_creating_worktree_failed_title"
    S.open_creating_worktree_failed_title;
  List.iter
    (fun (sf, pf_) ->
      p
        (Printf.sprintf "open_refresh_failed[%b,%b]" sf pf_)
        (S.open_refresh_failed ~sessions_failed:sf ~projects_failed:pf_))
    [ (true, true); (true, false); (false, true); (false, false) ];
  po "open_no_matches.none" (Some (S.open_no_matches ~session_list_shortcut:None));
  p "open_no_matches.some"
    (S.open_no_matches ~session_list_shortcut:(Some "ctrl+s"));
  let now = 1_700_000_000_000. in
  List.iter
    (fun delta ->
      p
        (Printf.sprintf "open_time_ago[%g]" delta)
        (S.open_time_ago ~now_ms:now (now -. delta)))
    [ -60_000.; 0.; 30_000.; 59_999.; 60_000.; 119_999.; 3_540_000.;
      3_600_000.; 82_800_000.; 86_400_000.; 2_505_600_000.;
      2_592_000_000.; 31_104_000_000.; 31_536_000_000.;
      63_072_000_000.; 1e15 ];
  List.iteri
    (fun i target ->
      let encoded = S.open_encode_target target in
      p (Printf.sprintf "open_encode[%d]" i) encoded;
      match S.open_decode_target encoded with
      | Some (S.Open_session id) ->
          p (Printf.sprintf "open_decode[%d]" i) ("session:" ^ id)
      | Some (S.Open_project { directory; project_id }) ->
          p
            (Printf.sprintf "open_decode[%d]" i)
            ("project:" ^ Option.value project_id ~default:"-" ^ "|"
           ^ directory)
      | None -> p (Printf.sprintf "open_decode[%d]" i) "none")
    [ S.Open_session "abc"; S.Open_session "";
      S.Open_project { directory = "/a/b"; project_id = Some "p1" };
      S.Open_project { directory = "/a/b"; project_id = None };
      S.Open_project { directory = ""; project_id = Some "" } ];
  List.iteri
    (fun i value ->
      match S.open_decode_target value with
      | Some (S.Open_session id) ->
          p (Printf.sprintf "open_decode_raw[%d]" i) ("session:" ^ id)
      | Some (S.Open_project { directory; project_id }) ->
          p
            (Printf.sprintf "open_decode_raw[%d]" i)
            ("project:" ^ Option.value project_id ~default:"-" ^ "|"
           ^ directory)
      | None -> p (Printf.sprintf "open_decode_raw[%d]" i) "none")
    [ ""; "session:"; "session:x"; "project:"; "project:pid";
      "project:pid\n/dir"; "project:\n/dir"; "other:x"; "session";
      "project:a\nb\nc" ];
  let mk_session id title directory updated attention in_tab =
    { S.session_id = id; title; directory; project_name = None;
      project_canonical = None; updated_ms = updated; attention;
      running = false; in_tab; parent_id = None; archived = false }
  in
  let sessions =
    [ mk_session "s1" "First" "/home/u/alpha" (now -. 60_000.) false false;
      mk_session "s2" "Second" "/home/u/beta" (now -. 3_600_000.) true false;
      mk_session "s3" "Third" "/home/u/alpha" (now -. 120_000.) false true;
      mk_session "s1" "Dupe" "/home/u/alpha" now false false;
      { (mk_session "s4" "Child" "/home/u/beta" now false false) with
        parent_id = Some "s2" };
      { (mk_session "s5" "Archived" "/home/u/gamma" now false false) with
        archived = true };
      mk_session "s6" "Sixth" "/srv/delta" (now -. 86_400_000.) true true ]
  in
  let psessions tag xs =
    pi (tag ^ "#") (List.length xs);
    List.iteri
      (fun i (s : S.open_session) ->
        p (Printf.sprintf "%s[%d]" tag i) s.session_id)
      xs
  in
  psessions "visible.empty"
    (S.open_visible_sessions ~filter:"" ~matched_id:None sessions);
  psessions "visible.filter"
    (S.open_visible_sessions ~filter:"alp" ~matched_id:None sessions);
  psessions "visible.spaces"
    (S.open_visible_sessions ~filter:"   " ~matched_id:None sessions);
  psessions "visible.matched_child"
    (S.open_visible_sessions ~filter:"" ~matched_id:(Some "s4") sessions);
  psessions "visible.matched_archived"
    (S.open_visible_sessions ~filter:"" ~matched_id:(Some "s5") sessions);
  let many =
    List.init 15 (fun i ->
        mk_session
          (Printf.sprintf "m%d" i) "T" "/d"
          (now -. float_of_int (i * 60_000))
          (i < 3) false)
  in
  psessions "visible.many"
    (S.open_visible_sessions ~filter:"" ~matched_id:None many);
  let many_attention =
    List.init 15 (fun i ->
        mk_session
          (Printf.sprintf "a%d" i) "T" "/d"
          (now -. float_of_int (i * 60_000))
          (i < 12) false)
  in
  psessions "visible.many_attention"
    (S.open_visible_sessions ~filter:"" ~matched_id:None many_attention);
  psessions "visible.none"
    (S.open_visible_sessions ~filter:"" ~matched_id:None []);
  List.iteri
    (fun i session ->
      p (Printf.sprintf "open_label[%d]" i) (S.open_session_label session))
    [ mk_session "x" "T" "/home/u/alpha" now false false;
      { (mk_session "x" "T" "/home/u/alpha" now false false) with
        project_name = Some "Alpha" };
      { (mk_session "x" "T" "/home/u/alpha" now false false) with
        project_name = Some "My Project";
        project_canonical = Some "/home/u/alpha" };
      { (mk_session "x" "T" "/home/u/worktree1" now false false) with
        project_name = Some "My Project";
        project_canonical = Some "/home/u/alpha" };
      { (mk_session "x" "T" "/" now false false) with
        project_name = Some "Root" };
      mk_session "x" "T" "" now false false ];
  let projects =
    [ { S.project_id = Some "p1"; canonical = "/home/u/alpha";
        name = Some "Alpha"; vcs_git = true };
      { S.project_id = Some "p2"; canonical = "/home/u/beta";
        name = None; vcs_git = false };
      { S.project_id = None; canonical = "/"; name = Some "Root";
        vcs_git = true };
      { S.project_id = Some "p1"; canonical = "/home/u/alpha";
        name = Some "Dupe"; vcs_git = false };
      { S.project_id = None; canonical = "/srv/delta"; name = None;
        vcs_git = true } ]
  in
  pdialog "open_dialog"
    (S.open_dialog ~now_ms:now ~home:"/home/u"
       ~current_directory:"/home/u/beta"
       ~current_session_id:(Some "s1") ~filter:"" ~matched_id:None
       sessions projects);
  pdialog "open_dialog.light_nocolor"
    (S.open_dialog ~theme:Tui_theme.opencode_light ~color_enabled:false
       ~now_ms:now ~home:"/home/u" ~current_directory:"/elsewhere"
       ~current_session_id:None ~filter:"x" ~matched_id:(Some "s4")
       sessions projects);
  pdialog "open_dialog.empty"
    (S.open_dialog ~now_ms:now ~home:"/home/u" ~current_directory:""
       ~current_session_id:None ~filter:"" ~matched_id:None [] []);
  pdialog "open_worktrees"
    (S.open_worktrees_dialog ~home:"/home/u"
       ~project_name:(Some "Alpha") ~canonical:"/home/u/alpha"
       ~current_directory:"/home/u/alpha-wt2"
       [ "/home/u/alpha-wt1"; "/home/u/alpha"; "/home/u/alpha-wt2";
         "/home/u/alpha-wt1" ]);
  pdialog "open_worktrees.noname"
    (S.open_worktrees_dialog ~home:"/home/u" ~project_name:None
       ~canonical:"/srv/proj" ~current_directory:"/srv/proj" []);
  p "open_new_worktree_title.some" (S.open_new_worktree_title (Some "Alpha"));
  p "open_new_worktree_title.none" (S.open_new_worktree_title None)
  ;
  (* ---- DialogWorkspaces ---- *)
  pls "workspaces_empty.failed"
    (S.workspaces_empty_lines (S.Workspaces_failed "boom"));
  pls "workspaces_empty.loading"
    (S.workspaces_empty_lines S.Workspaces_loading);
  pls "workspaces_empty.loaded"
    (S.workspaces_empty_lines S.Workspaces_loaded);
  let roots =
    [ { Worktree.directory = "/home/u/alpha"; strategy = Some "git" };
      { Worktree.directory = "/home/u/beta"; strategy = None };
      { Worktree.directory = "/srv/long/project/path"; strategy = None };
      { Worktree.directory = "/home/u/alpha-wt"; strategy = Some "git" } ]
  in
  let bindings =
    [ { Worktree.session_id = "s1"; parent_id = None; project_id = "p1";
        directory = "/home/u/alpha/sub/dir"; workspace_id = None;
        subpath = Some "sub/dir" };
      { Worktree.session_id = "s2"; parent_id = None; project_id = "p1";
        directory = "/home/u/beta"; workspace_id = None;
        subpath = Some "." };
      { Worktree.session_id = "s3"; parent_id = None; project_id = "p2";
        directory = "/home/u/alpha/other"; workspace_id = None;
        subpath = Some "other" };
      { Worktree.session_id = "s4"; parent_id = None; project_id = "p1";
        directory = "/home/u/alpha/sub/dir"; workspace_id = None;
        subpath = Some "sub/dir" };
      { Worktree.session_id = "s5"; parent_id = None; project_id = "p1";
        directory = "/outside/place"; workspace_id = None;
        subpath = Some "place" } ]
  in
  pdialog "workspaces_dialog"
    (S.workspaces_dialog ~roots
       ~current_directory:(Some "/home/u/alpha/sub/dir") ~sessions:bindings
       ~project_id:"p1" ~home:"/home/u" ~to_delete:None ~removing:None ());
  pdialog "workspaces_dialog.failed"
    (S.workspaces_dialog ~load:(S.Workspaces_failed "net down")
       ~session_route:false ~roots ~current_directory:None
       ~sessions:bindings ~project_id:"p1" ~home:"/home/u"
       ~to_delete:(Some "/home/u/beta") ~removing:(Some "/home/u/alpha-wt")
       ());
  pdialog "workspaces_dialog.loading_empty"
    (S.workspaces_dialog ~load:S.Workspaces_loading ~roots:[]
       ~current_directory:None ~sessions:[] ~project_id:"p1"
       ~home:"/home/u" ~to_delete:None ~removing:None ());
  pdialog "workspaces_dialog.nocurrent"
    (S.workspaces_dialog ~roots
       ~current_directory:(Some "/nowhere/at/all") ~sessions:bindings
       ~project_id:"p1" ~home:"/home/u" ~to_delete:None ~removing:None ());
  List.iteri
    (fun i value ->
      match S.workspace_decode value with
      | Some (Worktree.Directory { directory; subdirectory }) ->
          p
            (Printf.sprintf "workspace_decode[%d]" i)
            (directory ^ "|" ^ if subdirectory then "sub" else "root")
      | Some (Worktree.New name) ->
          p (Printf.sprintf "workspace_decode[%d]" i) ("new:" ^ name)
      | None -> p (Printf.sprintf "workspace_decode[%d]" i) "none")
    [ "/a/b\nsub"; "/a/b\nroot"; "/a/b\nother"; "nonl"; "\nsub"; "/a\nb\nsub" ];
  (* ---- DialogHighlights ---- *)
  p "highlights_title" (S.highlights_title "2.5.1");
  List.iter
    (fun h ->
      pi (Printf.sprintf "highlights_max_height[%d]" h)
        (S.highlights_max_height ~terminal_height:h))
    [ 0; 5; 10; 24; 40; 100; -10 ];
  List.iter
    (fun (width, body) ->
      pls
        (Printf.sprintf "highlight_body[%d|%s]" width (esc body))
        (S.highlight_body_lines ~width body))
    [ (20, "Use `opencode run` to start"); (10, "`a` `b` `c`");
      (0, "no wrap here"); (15, "") ];
  let highlights =
    [ { S.highlight_title = "Feature A";
        body = "Something `new` arrived for everyone today" };
      { S.highlight_title = "Fix B"; body = "A bug was squashed" } ]
  in
  pls "highlights_lines" (S.highlights_lines ~width:24 highlights);
  pls "highlights_lines.empty" (S.highlights_lines ~width:24 []);
  ppanel "highlights_panel"
    (S.highlights_panel ~version:"2.5.1" ~width:60 ~max_height:4 ~offset:1
       highlights);
  ppanel "highlights_panel.narrow"
    (S.highlights_panel ~color_enabled:false ~version:"1.0" ~width:10
       ~max_height:100 ~offset:0 highlights);
  (* ---- DialogPair ---- *)
  p "pair_title" S.pair_title;
  p "pair_loading" S.pair_loading;
  p "pair_error_title" S.pair_error_title;
  p "pair_error_hint" S.pair_error_hint;
  p "pair_loopback_hint" S.pair_loopback_hint;
  List.iteri
    (fun i (code, url) ->
      p (Printf.sprintf "pair_link[%d]" i) (S.pair_link ~code url))
    [ ("abc123", "http://localhost:4096");
      ("abc123", "http://localhost:4096/");
      ("", "https://example.com/base");
      ("x", "") ];
  List.iteri
    (fun i url -> p (Printf.sprintf "url_hostname[%d]" i) (S.url_hostname url))
    [ "http://localhost:4096/path"; "https://example.com";
      "http://127.0.0.1:8080/a/b"; "http://[::1]:4096/x";
      "http://[::1/x"; "localhost:4096"; "no-slash";
      "ftp://user@host:21/dir"; "http://host"; "a/b/c";
      "http://host:port:extra/x" ];
  let ppair_info tag urls code expires =
    let info = S.pair_info_of ~urls ~code ~expires_in:expires in
    pls (tag ^ ".links") info.links;
    po (tag ^ ".localhost") info.localhost;
    pi (tag ^ ".minutes") info.minutes;
    pb (tag ^ ".loopback") info.loopback;
    info
  in
  let info1 =
    ppair_info "pair_info.local"
      [ "http://127.0.0.1:4096"; "http://192.168.1.5:4096/" ] "code42" 600
  in
  let _ =
    ppair_info "pair_info.remote" [ "https://example.com:8443/app" ] "zz" 95
  in
  let _ = ppair_info "pair_info.empty" [] "zz" 0 in
  let _ =
    ppair_info "pair_info.ipv6" [ "http://[::1]:4096" ] "c" 3600
  in
  let _ =
    ppair_info "pair_info.round" [ "http://localhost" ] "c" 89
  in
  let _ =
    ppair_info "pair_info.round2" [ "http://localhost" ] "c" 90
  in
  pls "pair_lines.loading" (S.pair_lines ~width:40 S.Pair_loading);
  pls "pair_lines.failed" (S.pair_lines ~width:40 (S.Pair_failed "dns fail"));
  pls "pair_lines.loaded" (S.pair_lines ~width:40 (S.Pair_loaded info1));
  pls "pair_lines.loaded_narrow"
    (S.pair_lines ~width:18 (S.Pair_loaded info1));
  pls "pair_lines.loaded_empty"
    (S.pair_lines ~width:40
       (S.Pair_loaded
          { S.links = []; localhost = None; minutes = 1; loopback = false }));
  ppanel "pair_panel"
    (S.pair_panel ~width:72 (S.Pair_loaded info1));
  ppanel "pair_panel.loading" (S.pair_panel ~width:40 S.Pair_loading);
  (match
     try
       Ok
         (S.pair_lines ~width:40
            (S.Pair_loaded
               { S.links = [ String.make 3000 'a' ]; localhost = None;
                 minutes = 5; loopback = false }))
     with Invalid_argument msg -> Error msg
   with
   | Ok lines -> pls "pair_lines.qr_error" lines
   | Error msg -> p "pair_lines.qr_error" ("Invalid_argument:" ^ msg))
  ;
  (* ---- DialogUpdate ---- *)
  let update_states =
    [ S.Update_checking; S.Update_available;
      S.Update_available_version "2.6.0"; S.Update_installing "2.6.0";
      S.Update_installed; S.Update_installed_version "2.6.0";
      S.Update_current; S.Update_unavailable "no channel";
      S.Update_failed "disk full"; S.Update_check_failed "offline" ]
  in
  List.iteri
    (fun i state ->
      p (Printf.sprintf "update_title[%d]" i) (S.update_title state);
      pls (Printf.sprintf "update_lines[%d]" i) (S.update_lines state);
      pls (Printf.sprintf "update_buttons[%d]" i) (S.update_buttons state);
      List.iter
        (fun active ->
          p
            (Printf.sprintf "update_confirm[%d,%d]" i active)
            (match
               try Ok (S.update_confirm state active)
               with Invalid_argument msg -> Error msg
             with
             | Ok S.Update_skip -> "skip"
             | Ok S.Update_install -> "install"
             | Ok S.Update_restart -> "restart"
             | Ok S.Update_none -> "none"
             | Error msg -> "Invalid_argument:" ^ msg);
          List.iter
            (fun step ->
              pi
                (Printf.sprintf "update_move[%d,%d,%d]" i active step)
                (S.update_move state active step))
            [ -2; -1; 1; 2; 5 ])
        [ -1; 0; 1; 2; 3 ];
      List.iter
        (fun remote ->
          match S.update_notification_of_state ~remote state with
          | Some n ->
              p
                (Printf.sprintf "update_notification[%d,%b]" i remote)
                ((match n.Tui_feature.kind with
                  | `Available -> "available"
                  | `Installed -> "installed")
                ^ "|" ^ n.version ^ "|"
                ^ if n.remote then "remote" else "local")
          | None ->
              p (Printf.sprintf "update_notification[%d,%b]" i remote) "none")
        [ false; true ];
      ppanel
        (Printf.sprintf "update_panel[%d]" i)
        (S.update_panel ~active:1 state))
    update_states;
  ppanel "update_panel.active0"
    (S.update_panel ~active:0 (S.Update_available_version "3.0"));
  ppanel "update_panel.active9"
    (S.update_panel ~active:9 S.Update_installed);
  (* ---- DialogExperiments ---- *)
  pi "experiments#" (List.length S.experiments);
  List.iteri
    (fun i (e : S.experiment) ->
      p (Printf.sprintf "experiment[%d].id" i) e.experiment_id;
      p (Printf.sprintf "experiment[%d].title" i) e.experiment_title;
      p (Printf.sprintf "experiment[%d].description" i)
        e.experiment_description;
      pb (Printf.sprintf "experiment[%d].default" i) e.experiment_default;
      po (Printf.sprintf "experiment[%d].flag" i) e.experiment_flag)
    S.experiments;
  p "experiments_title" S.experiments_title;
  p "experiments_empty" S.experiments_empty;
  let flag_table table flag =
    Option.value (List.assoc_opt flag table) ~default:false
  in
  List.iteri
    (fun ci (config, flags, envs, saving) ->
      List.iteri
        (fun i experiment ->
          pb
            (Printf.sprintf "experiment_enabled[%d,%d]" ci i)
            (S.experiment_enabled ~config
               ~flag_enabled:(flag_table flags) experiment);
          p
            (Printf.sprintf "experiment_env_locked[%d,%d]" ci i)
            (S.experiment_env_locked_message experiment);
          p
            (Printf.sprintf "experiment_change[%d,%d]" ci i)
            (match
               S.experiment_change ~config ~flag_enabled:(flag_table flags)
                 ~flag_source_env:(flag_table envs) ~saving experiment
             with
             | S.Experiment_toggle (id, next) ->
                 "toggle:" ^ id ^ ":" ^ if next then "on" else "off"
             | S.Experiment_env_locked msg -> "locked:" ^ msg
             | S.Experiment_saving -> "saving"))
        S.experiments;
      pdialog
        (Printf.sprintf "experiments_dialog[%d]" ci)
        (S.experiments_dialog ~config ~flag_enabled:(flag_table flags) ()))
    [ ([], [], [], false);
      ( [ ("new-designs", false); ("client-mcp", true) ],
        [ ("rich_media", true) ], [ ("rich_media", true) ], false );
      ([ ("rich_media", true) ], [], [], true);
      ( [ ("session-find", true); ("session-find", false) ],
        [ ("rich_media", false); ("rich_media", true) ], [], false ) ];
  (* ---- DialogStash ---- *)
  p "stash_title" S.stash_title;
  p "stash_delete_shortcut" S.stash_delete_shortcut;
  List.iter
    (fun delta ->
      p
        (Printf.sprintf "stash_relative[%g]" delta)
        (S.stash_relative_time ~now_ms:now
           ~datetime:(fun ts -> Printf.sprintf "DT%g" ts)
           (now -. delta)))
    [ -1000.; 0.; 59_000.; 60_000.; 3_540_000.; 3_600_000.;
      82_800_000.; 86_400_000.; 518_400_000.; 604_800_000.; 1e12 ];
  List.iter
    (fun (max_length, text) ->
      p
        (Printf.sprintf "stash_preview[%d|%s]" max_length (esc text))
        (S.stash_preview ~max_length text))
    [ (50, "hello"); (50, "  padded  \nsecond line");
      (10, "a very long prompt that keeps going");
      (50, ""); (5, "日本語のテキスト");
      (50, "\nstarts empty") ];
  p "stash_preview.default" (S.stash_preview (String.make 80 'x'));
  List.iteri
    (fun i text -> pi (Printf.sprintf "stash_line_count[%d]" i)
        (S.stash_line_count text))
    [ ""; "one"; "a\nb"; "a\nb\n"; "\n\n" ];
  let stash_entries =
    [ { S.stash_id = "st1"; text = "first prompt";
        timestamp_ms = now -. 60_000. };
      { S.stash_id = "st2"; text = "multi\nline\nprompt here";
        timestamp_ms = now -. 3_600_000. };
      { S.stash_id = "st3"; text = "old one";
        timestamp_ms = now -. 700_000_000. } ]
  in
  pdialog "stash_dialog"
    (S.stash_dialog ~now_ms:now
       ~datetime:(fun ts -> Printf.sprintf "DT%g" ts)
       ~to_delete:None stash_entries);
  pdialog "stash_dialog.deleting"
    (S.stash_dialog ~now_ms:now
       ~datetime:(fun ts -> Printf.sprintf "DT%g" ts)
       ~to_delete:(Some "st2") stash_entries);
  pdialog "stash_dialog.empty"
    (S.stash_dialog ~now_ms:now ~datetime:(fun _ -> "DT") ~to_delete:None []);
  List.iteri
    (fun i (to_delete, id) ->
      p
        (Printf.sprintf "stash_delete_step[%d]" i)
        (match S.stash_delete_step ~to_delete id with
         | S.Stash_arm x -> "arm:" ^ x
         | S.Stash_delete_now x -> "delete:" ^ x))
    [ (None, "st1"); (Some "st1", "st1"); (Some "st2", "st1") ];
  (* ---- DialogImagePreview ---- *)
  List.iter
    (fun (index, count) ->
      p (Printf.sprintf "image_title[%d,%d]" index count)
        (S.image_title ~index ~count))
    [ (0, 1); (2, 5); (-1, 0) ];
  List.iter
    (fun h -> pi (Printf.sprintf "image_height[%d]" h)
        (S.image_height ~terminal_height:h))
    [ 0; 10; 11; 24; 100 ];
  List.iter
    (fun (count, initial) ->
      pi (Printf.sprintf "image_clamp[%d,%d]" count initial)
        (S.image_clamp_index ~count initial);
      List.iter
        (fun dir ->
          pi (Printf.sprintf "image_move[%d,%d,%d]" count initial dir)
            (S.image_move ~count initial dir))
        [ -1; 1; 2 ])
    [ (0, 0); (1, 0); (3, 0); (3, 2); (3, 5); (3, -2); (5, 4) ];
  let images =
    [ { S.uri = "file:///tmp/a.png"; mention = Some "@a.png" };
      { S.uri = "data:image/png;base64,xyz"; mention = None } ]
  in
  List.iteri
    (fun i item ->
      List.iter
        (fun failed ->
          p (Printf.sprintf "image_footer[%d,%b]" i failed)
            (S.image_footer_label ~failed ~index:i item))
        [ false; true ])
    images;
  ppanel "image_panel" (S.image_panel ~failed:false ~index:0 images);
  ppanel "image_panel.second" (S.image_panel ~failed:true ~index:5 images);
  ppanel "image_panel.empty" (S.image_panel ~failed:false ~index:0 []);
  ppanel "image_panel.single"
    (S.image_panel ~failed:false ~index:0 [ List.hd images ])
  ;
  (* ---- rich media ---- *)
  let mk_media ?name ?path ?source ?mention ~id ~kind ~mime uri =
    S.media_make ?name ?path ?source ?mention ~id ~kind ~mime uri
  in
  List.iteri
    (fun i name -> po (Printf.sprintf "media_mime[%d]" i)
        (S.media_mime_of_name name))
    [ "a.gif"; "a.JPEG"; "a.jpg"; "a.png"; "a.webp"; "a.mp4"; "a.mov";
      "a.m4v"; "a.bmp"; "a.svg"; "a.avif"; "noext"; ".png";
      "archive.tar.gz"; "a.png.backup"; "" ];
  let pmedia_kind tag = function
    | S.Media_image -> p tag "image"
    | S.Media_video -> p tag "video"
    | S.Media_other -> p tag "other"
  in
  List.iteri
    (fun i (mime, name) ->
      pmedia_kind (Printf.sprintf "media_kind[%d]" i)
        (S.media_kind_of ~mime ?name ()))
    [ ("image/png", None); ("IMAGE/JPEG", None); ("video/mp4", None);
      ("application/pdf", None); ("", Some "a.png");
      ("application/octet-stream", Some "a.mp4");
      ("", Some "a.txt"); ("", None); ("text/plain", Some "a.png");
      ("image", Some "a.mov") ];
  pls "media_playable_mimes" S.media_playable_mimes;
  let media_items =
    [ mk_media ~id:"m1" ~kind:S.Media_video ~mime:"video/mp4" "file:///v/a.mp4";
      mk_media ~id:"m2" ~kind:S.Media_video ~mime:"video/webm"
        ~path:"/v/b.mp4" "file:///v/b.webm";
      mk_media ~id:"m3" ~kind:S.Media_video ~mime:""
        ~name:"clip.MOV" "https://x/clip";
      mk_media ~id:"m4" ~kind:S.Media_image ~mime:"image/png"
        ~name:"/pics/cat.png" "file:///pics/cat.png";
      mk_media ~id:"m5" ~kind:S.Media_other ~mime:"application/pdf"
        "file:///docs/a.pdf";
      mk_media ~id:"m6" ~kind:S.Media_video ~mime:"VIDEO/QUICKTIME"
        "https://x/v" ]
  in
  List.iteri
    (fun i item ->
      pb (Printf.sprintf "media_playable[%d]" i) (S.media_is_playable item);
      p (Printf.sprintf "media_name[%d]" i) (S.media_name item);
      po (Printf.sprintf "media_path[%d]" i) (S.media_path item);
      p (Printf.sprintf "media_source_key[%d]" i) (S.media_source_key item);
      match S.media_unsupported item with
      | Some lines -> pls (Printf.sprintf "media_unsupported[%d]" i) lines
      | None -> p (Printf.sprintf "media_unsupported[%d]" i) "none")
    media_items;
  List.iteri
    (fun i name -> p (Printf.sprintf "media_basename[%d]" i)
        (S.media_basename name))
    [ "/a/b/c.png"; "C:\\Users\\dev\\pic.png"; "\\\\server\\share\\pic.png";
      "plain.png"; "/a/b/"; "C:/Users/dev/pic.png"; "a\\b\\c.png";
      "C:\\mixed/path\\file.png"; "" ];
  List.iteri
    (fun i text -> p (Printf.sprintf "percent_decode[%d]" i)
        (S.media_percent_decode text))
    [ "plain"; "a%20b"; "%41%42"; "%zz"; "%4"; "%"; "100%25";
      "caf%C3%A9"; "%2f%2F"; "a+b" ];
  List.iteri
    (fun i item ->
      po (Printf.sprintf "media_path2[%d]" i) (S.media_path item);
      p (Printf.sprintf "media_source_key2[%d]" i) (S.media_source_key item))
    [ mk_media ~id:"a" ~kind:S.Media_image ~mime:"image/png"
        ~path:"/local/a.png" "https://x/a.png";
      mk_media ~id:"b" ~kind:S.Media_image ~mime:"image/png"
        "file:///home/u/a%20b.png";
      mk_media ~id:"c" ~kind:S.Media_image ~mime:"image/png"
        "file://server/share/a.png";
      mk_media ~id:"d" ~kind:S.Media_image ~mime:"image/png"
        "file:///C:/Users/dev/a.png";
      mk_media ~id:"e" ~kind:S.Media_image ~mime:"image/png"
        ~source:"file:///src/a.png" "https://x/a.png";
      mk_media ~id:"f" ~kind:S.Media_image ~mime:"image/png"
        ~source:"https://x/a.png" "https://x/a.png";
      mk_media ~id:"g" ~kind:S.Media_image ~mime:"image/png"
        "FILE:///UP/A.PNG";
      mk_media ~id:"h" ~kind:S.Media_image ~mime:"image/png"
        "file:relative/a.png";
      mk_media ~id:"i" ~kind:S.Media_image ~mime:"image/png"
        "file://hostonly";
      mk_media ~id:"j" ~kind:S.Media_image ~mime:"image/png"
        ~path:"c:\\pics\\a.png" "file:///c:/pics/a.png" ];
  let viewer_pool =
    [ mk_media ~id:"v1" ~kind:S.Media_image ~mime:"image/png"
        "file:///a.png";
      mk_media ~id:"v2" ~kind:S.Media_video ~mime:"video/mp4"
        "https://x/v.mp4";
      mk_media ~id:"v3" ~kind:S.Media_image ~mime:"image/png"
        ~path:"/a.png" "https://y/a.png";
      mk_media ~id:"v4" ~kind:S.Media_image ~mime:"image/png"
        "https://x/v.mp4" ]
  in
  let pviewer tag item =
    let items, index = S.media_viewer_items ?item viewer_pool in
    pi (tag ^ "#") (List.length items);
    List.iteri
      (fun i (m : S.media_item) ->
        p (Printf.sprintf "%s[%d]" tag i) m.media_id)
      items;
    pi (tag ^ ".index") index
  in
  pviewer "viewer.none" None;
  pviewer "viewer.v3" (Some (List.nth viewer_pool 2));
  pviewer "viewer.v4" (Some (List.nth viewer_pool 3));
  pviewer "viewer.unknown"
    (Some (mk_media ~id:"vx" ~kind:S.Media_image ~mime:"image/png"
             "file:///zz.png"));
  let empty_items, empty_index = S.media_viewer_items [] in
  pi "viewer.empty#" (List.length empty_items);
  pi "viewer.empty.index" empty_index;
  p "media_playable_hint" S.media_playable_hint;
  List.iter
    (fun seconds ->
      p (Printf.sprintf "format_duration[%g]" seconds)
        (S.media_format_duration seconds);
      p (Printf.sprintf "format_timecode[%g]" seconds)
        (S.media_format_timecode seconds))
    [ -5.; 0.; 0.4; 0.5; 9.5; 59.4; 59.5; 60.; 61.; 599.; 3599.;
      3600.; 3661.; 36000.; 86399. ];
  List.iter
    (fun h ->
      pb (Printf.sprintf "media_roomy[%d]" h) (S.media_roomy ~height:h);
      List.iter
        (fun count ->
          pb (Printf.sprintf "media_filmstrip[%d,%d]" h count)
            (S.media_filmstrip ~height:h ~count))
        [ 0; 1; 2; 10 ])
    [ 0; 21; 22; 23; 24; 40 ];
  List.iter
    (fun (width, count, index) ->
      let card, first, shown = S.media_strip ~width ~count ~index in
      p (Printf.sprintf "media_strip[%d,%d,%d]" width count index)
        (Printf.sprintf "%d,%d,%d" card first shown))
    [ (80, 5, 0); (80, 5, 4); (40, 10, 5); (20, 3, 1); (200, 3, 2);
      (80, 0, 0); (80, 1, 0); (10, 4, 2); (120, 20, 19) ];
  List.iter
    (fun width -> pi (Printf.sprintf "pip_width[%d]" width)
        (S.media_pip_width ~width))
    [ 0; 10; 24; 30; 72; 100; 144; 200; -5 ];
  List.iter
    (fun (width, height, aspect) ->
      pi
        (Printf.sprintf "pip_video_height[%d,%d]" width height)
        (S.media_pip_video_height ~width ~height ?aspect ()))
    [ (48, 40, None); (48, 10, None); (24, 24, Some 1.0);
      (48, 40, Some 0.5); (10, 100, Some 4.0); (48, 3, None) ];
  List.iteri
    (fun i (width, height, pip_width, video_height, moved) ->
      let left, top =
        S.media_pip_place ~width ~height ~pip_width ~video_height ?moved ()
      in
      p (Printf.sprintf "pip_place[%d]" i) (Printf.sprintf "%d,%d" left top))
    [ (100, 40, 48, 14, None); (50, 20, 48, 14, None);
      (100, 40, 48, 14, Some (10, 5));
      (100, 40, 48, 14, Some (-5, 100));
      (30, 10, 48, 14, None) ];
  List.iter
    (fun (bar_width, total, gap, shown) ->
      pb
        (Printf.sprintf "show_total[%d,%s,%d,%b]" bar_width total gap shown)
        (S.media_show_total ~bar_width ~total ~gap ~shown))
    [ (20, "1:00", 2, false); (15, "1:00", 2, false);
      (10, "1:00", 2, true); (9, "1:00", 2, true);
      (16, "10:00", 1, false); (15, "10:00", 1, false) ];
  List.iter
    (fun (width, position, duration) ->
      pi
        (Printf.sprintf "seek_head[%d,%g,%g]" width position duration)
        (S.media_seek_head ~width ~position ~duration))
    [ (20, 0., 100.); (20, 50., 100.); (20, 100., 100.);
      (20, 150., 100.); (20, 50., 0.); (1, 50., 100.);
      (21, 25., 100.); (20, -5., 100.) ];
  pi "media_keys_groups#" (List.length S.media_keys_groups);
  List.iteri
    (fun i (name, keys) ->
      p (Printf.sprintf "keys_group[%d]" i) name;
      ppairs (Printf.sprintf "keys_group[%d].keys" i) keys)
    S.media_keys_groups
  ;
  (* ---- DialogShellOutput ---- *)
  pi "shell_page_bytes" S.shell_page_bytes;
  pi "shell_poll_interval_ms" S.shell_poll_interval_ms;
  p "shell_title" S.shell_title;
  p "shell_omitted" S.shell_omitted;
  p "shell_loading" S.shell_loading;
  p "shell_no_output" S.shell_no_output;
  p "shell_missing" S.shell_missing;
  p "shell_retrying" S.shell_retrying;
  List.iter
    (fun h -> pi (Printf.sprintf "shell_height[%d]" h)
        (S.shell_height ~terminal_height:h))
    [ 0; 10; 15; 24; 40; 100 ];
  List.iteri
    (fun i status -> p (Printf.sprintf "shell_status[%d]" i)
        (S.shell_status_label status))
    [ S.Shell_running; S.Shell_timeout; S.Shell_killed;
      S.Shell_exited None; S.Shell_exited (Some 0);
      S.Shell_exited (Some 127) ];
  List.iteri
    (fun i output -> p (Printf.sprintf "shell_text[%d]" i)
        (S.shell_text output))
    [ "plain"; "\027[31mred\027[0m plain"; "a\r\nb\rc\n";
      "\027[1;32mgreen"; "unterminated \027[31"; "esc\027x";
      "\027[Kclear line"; "tab\there"; "\027]8;;http://x\007link" ];
  let big = String.make 70000 'a' ^ "END" in
  let tail_text, tail_omitted = S.shell_tail big in
  pi "shell_tail.big.len" (String.length tail_text);
  pb "shell_tail.big.omitted" tail_omitted;
  p "shell_tail.big.head" (String.sub tail_text 0 8);
  p "shell_tail.big.tail"
    (String.sub tail_text (String.length tail_text - 8) 8);
  let small_text, small_omitted = S.shell_tail "short" in
  p "shell_tail.small" small_text;
  pb "shell_tail.small.omitted" small_omitted;
  let exact = String.make S.shell_page_bytes 'b' in
  let exact_text, exact_omitted = S.shell_tail exact in
  pi "shell_tail.exact.len" (String.length exact_text);
  pb "shell_tail.exact.omitted" exact_omitted;
  List.iter
    (fun copied ->
      List.iter
        (fun kind ->
          let a, b = S.shell_copy_action ~copied kind in
          p
            (Printf.sprintf "shell_copy[%s,%s]"
               (match copied with
                | None -> "none"
                | Some S.Shell_copy_command -> "cmd"
                | Some S.Shell_copy_output -> "out")
               (match kind with
                | S.Shell_copy_command -> "cmd"
                | S.Shell_copy_output -> "out"))
            (a ^ "=" ^ b))
        [ S.Shell_copy_command; S.Shell_copy_output ])
    [ None; Some S.Shell_copy_command; Some S.Shell_copy_output ];
  ppanel "shell_panel.running"
    (S.shell_panel ~command:"ls -la /some/long/path" ~status:S.Shell_running
       ~output:(Some "file1\nfile2\n\027[32mgreen\027[0m")
       ~omitted:false ~error:None ~copied:None ~width:60 ~max_height:10
       ~offset:0 ());
  ppanel "shell_panel.loading"
    (S.shell_panel ~command:"sleep 5" ~status:S.Shell_running ~output:None
       ~omitted:false ~error:None ~copied:None ~width:60 ~max_height:10
       ~offset:0 ());
  ppanel "shell_panel.empty_error"
    (S.shell_panel ~command:"true" ~status:(S.Shell_exited (Some 1))
       ~output:(Some "") ~omitted:true
       ~error:(Some "Unable to read shell output. Retrying…")
       ~copied:(Some S.Shell_copy_output) ~width:40 ~max_height:3 ~offset:0
       ());
  ppanel "shell_panel.scrolled"
    (S.shell_panel ~command:"seq 20" ~status:(S.Shell_exited None)
       ~output:(Some (String.concat "\n"
                        (List.init 20 (fun i -> Printf.sprintf "line %d" i))))
       ~omitted:false ~error:None ~copied:(Some S.Shell_copy_command)
       ~width:30 ~max_height:5 ~offset:12 ());
  (* ---- DialogErrorDetails ---- *)
  let error_full =
    { S.error_title = "Component crashed"; source = Some "src/widget.tsx";
      error = "TypeError: x is not a function\n  at render (widget.tsx:10)";
      context = Some "while rendering sidebar";
      diagnostic_ref = Some "ref-123" }
  in
  let error_min =
    { S.error_title = "Oops"; source = None; error = "boom";
      context = None; diagnostic_ref = None }
  in
  p "error_text.full" (S.error_details_text error_full);
  p "error_text.min" (S.error_details_text error_min);
  p "error_prompt.full" (S.error_details_prompt error_full);
  p "error_prompt.min" (S.error_details_prompt error_min);
  pi "error_max_height" S.error_max_height;
  ppanel "error_panel.new"
    (S.error_panel ~copied:false ~width:100 ~offset:0 error_full);
  ppanel "error_panel.legacy_copied"
    (S.error_panel ~new_designs:false ~copied:true ~width:60 ~offset:0
       error_full);
  ppanel "error_panel.min_narrow"
    (S.error_panel ~copied:false ~width:20 ~offset:0 error_min);
  let error_long =
    { error_full with
      error =
        String.concat "\n"
          (List.init 30 (fun i -> Printf.sprintf "trace line %d" i)) }
  in
  ppanel "error_panel.scrolled"
    (S.error_panel ~copied:false ~width:80 ~offset:15 error_long);
  (* ---- DialogGoUpsell ---- *)
  p "go_url" S.go_url;
  p "go_upsell_title" S.go_upsell_title;
  pls "go_upsell_body" S.go_upsell_body;
  List.iter
    (fun (tz, ms) ->
      Unix.putenv "TZ" tz;
      p (Printf.sprintf "format_reset_time[%s,%g]" tz ms)
        (S.format_reset_time ms))
    [ ("UTC0", 0.); ("UTC0", 3_600_000.); ("UTC0", 43_200_000.);
      ("UTC0", 82_740_000.); ("CST-8", 0.); ("EST5", 0.);
      ("UTC0", -3_600_000.); ("CST-8", 1_700_000_000_000.);
      ("IST-5:30", 0.); ("UTC0", 86_399_999.) ];
  Unix.putenv "TZ" "UTC0";
  pls "go_body_reset.none" (S.go_upsell_body_with_reset None);
  pls "go_body_reset.some" (S.go_upsell_body_with_reset (Some "3:45 PM"));
  pls "go_upsell_actions" S.go_upsell_actions;
  List.iteri
    (fun i store ->
      pb (Printf.sprintf "go_should_show[%d]" i)
        (S.go_upsell_should_show ~now_ms:now store);
      let json = S.go_upsell_store_to_json store in
      p (Printf.sprintf "go_store_json[%d]" i)
        (match json with
         | Json.Object fields ->
             String.concat ","
               (List.map
                  (fun (k, v) ->
                    k ^ "="
                    ^ match v with
                      | Json.Number n -> n
                      | Json.Bool b -> if b then "true" else "false"
                      | _ -> "?")
                  fields)
         | _ -> "not-object"))
    [ { S.last_seen_at = None; dont_show = false };
      { S.last_seen_at = Some now; dont_show = false };
      { S.last_seen_at = Some (now -. 86_400_000.); dont_show = false };
      { S.last_seen_at = Some (now -. 86_399_999.); dont_show = false };
      { S.last_seen_at = Some 0.; dont_show = false };
      { S.last_seen_at = Some (-5.); dont_show = false };
      { S.last_seen_at = None; dont_show = true };
      { S.last_seen_at = Some 1_700_000_000_123.4; dont_show = true };
      { S.last_seen_at = Some 0.5; dont_show = false };
      { S.last_seen_at = Some 1.5; dont_show = false };
      { S.last_seen_at = Some 2.5; dont_show = false } ];
  List.iteri
    (fun i json ->
      let store = S.go_upsell_store_of_json json in
      (match store.last_seen_at with
       | Some v -> pf (Printf.sprintf "go_store_of[%d].last" i) v
       | None -> p (Printf.sprintf "go_store_of[%d].last" i) "-");
      pb (Printf.sprintf "go_store_of[%d].dont" i) store.dont_show)
    [ Json.Object
        [ ("lastSeenAt", Json.Number "1700000000000");
          ("dontShow", Json.Bool true) ];
      Json.Object [ ("lastSeenAt", Json.Number "1.5e3") ];
      Json.Object [ ("lastSeenAt", Json.String "123") ];
      Json.Object [ ("dontShow", Json.Bool false) ];
      Json.Object [];
      Json.Null;
      Json.Array [];
      Json.Object
        [ ("lastSeenAt", Json.Number "not-a-number");
          ("dontShow", Json.Number "1") ];
      Json.Object
        [ ("lastSeenAt", Json.Number "100");
          ("lastSeenAt", Json.Number "200") ];
      Json.Object [ ("lastSeenAt", Json.Number "-0") ];
      Json.Object [ ("lastSeenAt", Json.Number "0x1p4") ] ];
  List.iteri
    (fun i (error_type, input_empty, mode_normal, dialog_open, store) ->
      p (Printf.sprintf "limit_restore[%d]" i)
        (match
           S.limit_restore_decision ~error_type ~input_empty ~mode_normal
             ~dialog_open ~now_ms:now store
         with
         | S.Skip -> "skip"
         | S.Restore_only -> "restore"
         | S.Restore_and_offer -> "offer"))
    [ ("provider.free-limit", true, true, false,
       { S.last_seen_at = None; dont_show = false });
      ("provider.free-limit", true, true, true,
       { S.last_seen_at = None; dont_show = false });
      ("provider.free-limit", true, true, false,
       { S.last_seen_at = Some now; dont_show = false });
      ("provider.go-limit", true, true, false,
       { S.last_seen_at = None; dont_show = false });
      ("provider.go-access", true, true, false,
       { S.last_seen_at = None; dont_show = false });
      ("provider.free-limit", false, true, false,
       { S.last_seen_at = None; dont_show = false });
      ("provider.free-limit", true, false, false,
       { S.last_seen_at = None; dont_show = false });
      ("other.error", true, true, false,
       { S.last_seen_at = None; dont_show = false }) ];
  List.iteri
    (fun i text -> pb (Printf.sprintf "go_has_code[%d]" i)
        (S.go_upsell_has_code text))
    [ "enter ABCD-1234 to continue"; "code ABC-1234 short";
      "ABCD-123456 too long"; "abcd-1234 lowercase";
      "XABCD-12345Y"; "no code here"; "A1B2-C3D4";
      "prefix-ABCD-1234"; "ABCD-EFGH"; ""; "1234-5678";
      "ABCDE-1234 five first" ]
  ;
  (* ---- workspace changes / btw / goal / execute / export ---- *)
  p "ws_changes_title" S.workspace_file_changes_title;
  p "ws_changes_message" S.workspace_file_changes_message;
  List.iteri
    (fun i status -> p (Printf.sprintf "ws_change_label[%d]" i)
        (S.workspace_change_status_label status))
    [ "added"; "deleted"; "modified"; ""; "renamed" ];
  let change =
    { S.change_file = "src/main.ml"; change_status = "modified";
      change_additions = 12; change_deletions = 3 }
  in
  p "ws_change.file" change.change_file;
  p "ws_change.status" change.change_status;
  pi "ws_change.additions" change.change_additions;
  pi "ws_change.deletions" change.change_deletions;
  p "btw_title" S.btw_title;
  List.iter
    (fun h -> pi (Printf.sprintf "btw_max_height[%d]" h)
        (S.btw_max_height ~terminal_height:h))
    [ 0; 10; 13; 24; 40; 100 ];
  p "goal_title" S.goal_title;
  List.iteri
    (fun i status ->
      p (Printf.sprintf "goal_footer[%d]" i) (S.goal_footer_label status);
      p (Printf.sprintf "goal_status_label[%d]" i)
        (S.goal_status_label status);
      ppairs (Printf.sprintf "goal_actions[%d]" i) (S.goal_actions status))
    [ S.Goal_active; S.Goal_paused; S.Goal_complete ];
  List.iter
    (fun h -> pi (Printf.sprintf "goal_max_height[%d]" h)
        (S.goal_max_height ~terminal_height:h))
    [ 0; 10; 20; 24; 40; 100; -5 ];
  let goal =
    { S.goal_objective = "ship it"; goal_status = S.Goal_active;
      goal_reason = Some "user asked" }
  in
  p "goal.objective" goal.goal_objective;
  po "goal.reason" goal.goal_reason;
  p "execute_title" S.execute_title;
  List.iter
    (fun h -> pi (Printf.sprintf "execute_max_height[%d]" h)
        (S.execute_max_height ~terminal_height:h))
    [ 0; 10; 24; 40; 100 ];
  List.iter
    (fun copied ->
      List.iter
        (fun kind ->
          let a, b = S.execute_copy_action ~copied kind in
          p
            (Printf.sprintf "execute_copy[%s,%s]"
               (match copied with
                | None -> "none"
                | Some S.Execute_copy_code -> "code"
                | Some S.Execute_copy_output -> "out")
               (match kind with
                | S.Execute_copy_code -> "code"
                | S.Execute_copy_output -> "out"))
            (a ^ "=" ^ b))
        [ S.Execute_copy_code; S.Execute_copy_output ])
    [ None; Some S.Execute_copy_code; Some S.Execute_copy_output ];
  let execute_view =
    { S.execute_code = Some "print(1)"; execute_output = Some "1";
      execute_status = "done"; execute_failed = false;
      execute_completed = true }
  in
  po "execute.code" execute_view.execute_code;
  po "execute.output" execute_view.execute_output;
  p "execute.status" execute_view.execute_status;
  pb "execute.failed" execute_view.execute_failed;
  pb "execute.completed" execute_view.execute_completed;
  p "export_title" S.export_title;
  p "export_result_title" S.export_result_title;
  let export_options =
    { S.export_format = S.Export_json; export_location = S.Export_temp;
      export_thinking = true; export_tools = false;
      export_sanitize = true; export_active = "export" }
  in
  p "export.format"
    (match export_options.export_format with
     | S.Export_markdown -> "markdown"
     | S.Export_json -> "json");
  p "export.location"
    (match export_options.export_location with
     | S.Export_project -> "project"
     | S.Export_temp -> "temp");
  pb "export.thinking" export_options.export_thinking;
  pb "export.tools" export_options.export_tools;
  pb "export.sanitize" export_options.export_sanitize;
  p "export.active" export_options.export_active;
  (* ---- Toast ---- *)
  let ptoast tag (t : S.toast) =
    po (tag ^ ".title") t.toast_title;
    p (tag ^ ".message") t.message;
    p (tag ^ ".variant")
      (match t.variant with
       | S.Toast_info -> "info"
       | S.Toast_success -> "success"
       | S.Toast_warning -> "warning"
       | S.Toast_error -> "error");
    pi (tag ^ ".duration") t.duration_ms;
    po (tag ^ ".action") t.action_label
  in
  let pqueue tag (q : S.toast_queue) =
    (match q.current with
     | Some t -> ptoast (tag ^ ".current") t
     | None -> p (tag ^ ".current") "none");
    pi (tag ^ ".queue#") (List.length q.queue);
    List.iteri
      (fun i t -> ptoast (Printf.sprintf "%s.queue[%d]" tag i) t)
      q.queue;
    pb (tag ^ ".paused") q.paused;
    pi (tag ^ ".remaining") q.remaining_ms;
    pf (tag ^ ".started") q.started_at_ms;
    pi (tag ^ ".pending") (S.toast_pending q)
  in
  pqueue "toast.empty" S.toast_empty;
  let toast_a =
    S.toast_make ~title:"Saved" ~action_label:"undo"
      ~variant:S.Toast_success "File saved"
  in
  let toast_b = S.toast_error "Something failed" in
  let toast_c =
    S.toast_make ~duration_ms:2000 ~variant:S.Toast_info "FYI"
  in
  ptoast "toast.a" toast_a;
  ptoast "toast.b" toast_b;
  ptoast "toast.c" toast_c;
  let q1 = S.toast_show ~now_ms:1000. S.toast_empty toast_a in
  pqueue "toast.q1" q1;
  let q2 = S.toast_show ~now_ms:1500. q1 toast_b in
  pqueue "toast.q2" q2;
  let q3 = S.toast_show ~now_ms:1600. q2 toast_c in
  pqueue "toast.q3" q3;
  let q3dup = S.toast_show ~now_ms:1700. q3 toast_c in
  pqueue "toast.q3dup" q3dup;
  let q3same =
    S.toast_show ~now_ms:1800. q3
      (S.toast_make ~title:"Saved" ~duration_ms:9000 ~action_label:"undo"
         ~variant:S.Toast_success "File saved")
  in
  pqueue "toast.q3same" q3same;
  let q4 = S.toast_dismiss ~now_ms:2000. q3 in
  pqueue "toast.q4" q4;
  let q5, action = S.toast_activate ~now_ms:2100. q4 in
  pqueue "toast.q5" q5;
  po "toast.activate_action" action;
  let q6, action2 = S.toast_activate ~now_ms:2200. S.toast_empty in
  pqueue "toast.q6" q6;
  po "toast.activate_empty" action2;
  let qp = S.toast_pause ~now_ms:3000. q1 in
  pqueue "toast.paused" qp;
  pqueue "toast.paused_again" (S.toast_pause ~now_ms:4000. qp);
  pqueue "toast.paused_empty" (S.toast_pause ~now_ms:4000. S.toast_empty);
  let qr = S.toast_resume ~now_ms:5000. qp in
  pqueue "toast.resumed" qr;
  pqueue "toast.resumed_again" (S.toast_resume ~now_ms:6000. qr);
  pqueue "toast.resumed_empty" (S.toast_resume ~now_ms:6000. S.toast_empty);
  List.iter
    (fun (tag, q, at) -> pb ("toast_expired." ^ tag)
        (S.toast_expired ~now_ms:at q))
    [ ("before", q1, 5999.); ("at", q1, 6000.); ("after", q1, 9000.);
      ("paused", qp, 999999.); ("empty", S.toast_empty, 999999.);
      ("resumed_before", qr, 7999.); ("resumed_at", qr, 8000.) ];
  List.iteri
    (fun i variant ->
      pcolor (Printf.sprintf "toast_color[%d]" i)
        (S.toast_variant_color Tui_theme.default variant);
      pcolor (Printf.sprintf "toast_color_light[%d]" i)
        (S.toast_variant_color Tui_theme.opencode_light variant))
    [ S.Toast_info; S.Toast_success; S.Toast_warning; S.Toast_error ];
  let poverlay tag width q =
    match S.toast_overlay ~width q with
    | Some (row, col, lines) ->
        pi (tag ^ ".row") row;
        pi (tag ^ ".col") col;
        pls (tag ^ ".lines") lines
    | None -> p tag "none"
  in
  poverlay "overlay.empty" 80 S.toast_empty;
  poverlay "overlay.a80" 80 q1;
  poverlay "overlay.a40" 40 q1;
  poverlay "overlay.a20" 20 q1;
  poverlay "overlay.a13" 13 q1;
  poverlay "overlay.a14" 14 q1;
  poverlay "overlay.pending" 80 q3;
  (match S.toast_overlay ~color_enabled:false ~width:80 q1 with
   | Some (row, col, lines) ->
       pi "overlay.nocolor.row" row;
       pi "overlay.nocolor.col" col;
       pls "overlay.nocolor.lines" lines
   | None -> p "overlay.nocolor" "none");
  (match
     S.toast_overlay ~theme:Tui_theme.opencode_light ~width:60 q2
   with
   | Some (row, col, lines) ->
       pi "overlay.light.row" row;
       pi "overlay.light.col" col;
       pls "overlay.light.lines" lines
   | None -> p "overlay.light" "none");
  let long_toast =
    S.toast_show ~now_ms:0. S.toast_empty
      (S.toast_make ~variant:S.Toast_warning
         "This is a very long warning message that should wrap across \
          multiple lines in the toast surface")
  in
  poverlay "overlay.long" 50 long_toast;
  let title_toast =
    S.toast_show ~now_ms:0. S.toast_empty
      (S.toast_make ~title:"A rather long toast title here"
         ~action_label:"open" ~variant:S.Toast_info "body text")
  in
  poverlay "overlay.title" 40 title_toast;
  pls "overlay_toast.splice"
    (S.overlay_toast ~width:40 q1
       [ "line0"; "line1 content here"; "line2"; "line3"; "line4";
         "line5"; "line6" ]);
  pls "overlay_toast.empty"
    (S.overlay_toast ~width:40 S.toast_empty [ "a"; "b" ]);
  pls "overlay_toast.short"
    (S.overlay_toast ~width:40 q1 [ "only" ])
  ;
  (* ---- caller-fed screen data ---- *)
  let pdata tag (d : S.data) =
    p (tag ^ ".home") d.home;
    pi (tag ^ ".open_sessions#") (List.length d.open_sessions);
    List.iteri
      (fun i (s : S.open_session) ->
        let t = Printf.sprintf "%s.open_sessions[%d]" tag i in
        p (t ^ ".id") s.session_id;
        p (t ^ ".title") s.title;
        p (t ^ ".directory") s.directory;
        po (t ^ ".project_name") s.project_name;
        po (t ^ ".project_canonical") s.project_canonical;
        pf (t ^ ".updated_ms") s.updated_ms;
        pb (t ^ ".attention") s.attention;
        pb (t ^ ".running") s.running;
        pb (t ^ ".in_tab") s.in_tab;
        po (t ^ ".parent_id") s.parent_id;
        pb (t ^ ".archived") s.archived)
      d.open_sessions;
    pi (tag ^ ".open_projects#") (List.length d.open_projects);
    List.iteri
      (fun i (pr : S.open_project) ->
        let t = Printf.sprintf "%s.open_projects[%d]" tag i in
        po (t ^ ".project_id") pr.project_id;
        p (t ^ ".canonical") pr.canonical;
        po (t ^ ".name") pr.name;
        pb (t ^ ".vcs_git") pr.vcs_git)
      d.open_projects;
    pi (tag ^ ".open_worktrees#") (List.length d.open_worktrees);
    List.iteri
      (fun i (pid, dirs) ->
        p (Printf.sprintf "%s.open_worktrees[%d].id" tag i) pid;
        pls (Printf.sprintf "%s.open_worktrees[%d].dirs" tag i) dirs)
      d.open_worktrees;
    po (tag ^ ".open_matched_id") d.open_matched_id;
    pi (tag ^ ".workspace_roots#") (List.length d.workspace_roots);
    List.iteri
      (fun i (r : Worktree.directory_entry) ->
        p (Printf.sprintf "%s.workspace_roots[%d].directory" tag i)
          r.directory;
        po (Printf.sprintf "%s.workspace_roots[%d].strategy" tag i)
          r.strategy)
      d.workspace_roots;
    pi (tag ^ ".workspace_sessions#") (List.length d.workspace_sessions);
    List.iteri
      (fun i (s : Worktree.session_binding) ->
        let t = Printf.sprintf "%s.workspace_sessions[%d]" tag i in
        p (t ^ ".session_id") s.session_id;
        po (t ^ ".parent_id") s.parent_id;
        p (t ^ ".project_id") s.project_id;
        p (t ^ ".directory") s.directory;
        po (t ^ ".workspace_id") s.workspace_id;
        po (t ^ ".subpath") s.subpath)
      d.workspace_sessions;
    p (tag ^ ".workspace_project_id") d.workspace_project_id;
    po (tag ^ ".workspace_current_directory")
      d.workspace_current_directory;
    p (tag ^ ".workspace_load")
      (match d.workspace_load with
       | S.Workspaces_loading -> "loading"
       | S.Workspaces_failed m -> "failed:" ^ m
       | S.Workspaces_loaded -> "loaded");
    p (tag ^ ".highlights_version") d.highlights_version;
    pi (tag ^ ".highlights_items#") (List.length d.highlights_items);
    List.iteri
      (fun i (h : S.highlight) ->
        p (Printf.sprintf "%s.highlights_items[%d].title" tag i)
          h.highlight_title;
        p (Printf.sprintf "%s.highlights_items[%d].body" tag i) h.body)
      d.highlights_items;
    p (tag ^ ".pair_load")
      (match d.pair_load with
       | S.Pair_loading -> "loading"
       | S.Pair_failed m -> "failed:" ^ m
       | S.Pair_loaded info ->
           "loaded:" ^ String.concat "," info.links ^ "|"
           ^ Option.value info.localhost ~default:"-" ^ "|"
           ^ string_of_int info.minutes ^ "|"
           ^ if info.loopback then "loopback" else "remote");
    p (tag ^ ".update_state") (S.update_title d.update_state);
    pls (tag ^ ".update_lines") (S.update_lines d.update_state);
    ppairs (tag ^ ".experiments_config")
      (List.map (fun (k, v) -> (k, if v then "on" else "off"))
         d.experiments_config);
    pb (tag ^ ".session_scrollbar") d.session_scrollbar;
    pb (tag ^ ".mouse_enabled") d.mouse_enabled;
    pb (tag ^ ".session_thinking_show") d.session_thinking_show;
    pb (tag ^ ".session_grouping_auto") d.session_grouping_auto;
    p (tag ^ ".session_verbosity") d.session_verbosity;
    pb (tag ^ ".session_markdown_source") d.session_markdown_source;
    pb (tag ^ ".session_tps") d.session_tps;
    pb (tag ^ ".flag_rich_media") (d.experiments_flag_enabled "rich_media");
    pb (tag ^ ".flag_other") (d.experiments_flag_enabled "other");
    pb (tag ^ ".flag_env_rich") (d.experiments_flag_source_env "rich_media");
    pi (tag ^ ".stash_entries#") (List.length d.stash_entries);
    List.iteri
      (fun i (e : S.stash_entry) ->
        let t = Printf.sprintf "%s.stash_entries[%d]" tag i in
        p (t ^ ".id") e.stash_id;
        p (t ^ ".text") e.text;
        pf (t ^ ".timestamp_ms") e.timestamp_ms)
      d.stash_entries;
    pi (tag ^ ".images#") (List.length d.images);
    List.iteri
      (fun i (im : S.image_item) ->
        p (Printf.sprintf "%s.images[%d].uri" tag i) im.uri;
        po (Printf.sprintf "%s.images[%d].mention" tag i) im.mention)
      d.images;
    (match d.shell_view with
     | Some v ->
         p (tag ^ ".shell_view.command") v.shell_command;
         p (tag ^ ".shell_view.status") (S.shell_status_label v.shell_status);
         po (tag ^ ".shell_view.output") v.shell_output;
         pb (tag ^ ".shell_view.omitted") v.shell_omitted;
         po (tag ^ ".shell_view.error") v.shell_error
     | None -> p (tag ^ ".shell_view") "none");
    (match d.error_details with
     | Some e -> p (tag ^ ".error_details") (S.error_details_text e)
     | None -> p (tag ^ ".error_details") "none");
    pls (tag ^ ".diff_lines") d.diff_lines;
    pls (tag ^ ".plugin_lines") d.plugin_lines;
    pls (tag ^ ".stats_lines") d.stats_lines;
    pls (tag ^ ".terminal_lines") d.terminal_lines;
    pi (tag ^ ".diff_files#") (List.length d.diff_files);
    List.iteri
      (fun i (f : Tui_feature.diff_file) ->
        let t = Printf.sprintf "%s.diff_files[%d]" tag i in
        p (t ^ ".file") f.file;
        p (t ^ ".patch") f.patch;
        pi (t ^ ".additions") f.additions;
        pi (t ^ ".deletions") f.deletions;
        p (t ^ ".status") f.status)
      d.diff_files;
    p (tag ^ ".diff_source") d.diff_source;
    po (tag ^ ".diff_source_detail") d.diff_source_detail;
    pb (tag ^ ".diff_loading") d.diff_loading;
    pi (tag ^ ".plugin_entries#") (List.length d.plugin_entries);
    List.iteri
      (fun i (e : Tui_feature.plugin_entry) ->
        let t = Printf.sprintf "%s.plugin_entries[%d]" tag i in
        p (t ^ ".key") e.key;
        p (t ^ ".runtime")
          (match e.runtime with `Tui -> "tui" | `Server -> "server");
        pb (t ^ ".internal") e.internal;
        po (t ^ ".id") e.id;
        p (t ^ ".target") e.target;
        p (t ^ ".status") e.status;
        po (t ^ ".error") e.error;
        po (t ^ ".error_ref") e.error_ref;
        po (t ^ ".version") e.version;
        pb (t ^ ".outdated") e.outdated;
        pb (t ^ ".updating") e.updating;
        pb (t ^ ".local") e.local;
        po (t ^ ".package_target") e.package_target)
      d.plugin_entries;
    (match d.stats_input with
     | Some s ->
         pf (tag ^ ".stats.tokens") s.tokens;
         pi (tag ^ ".stats.streak") s.streak;
         pi (tag ^ ".stats.active_days") s.active_days;
         pi (tag ^ ".stats.sessions") s.sessions;
         pi (tag ^ ".stats.activity#") (List.length s.activity);
         List.iteri
           (fun i (a : Stats_debug.activity) ->
             p (Printf.sprintf "%s.stats.activity[%d].date" tag i) a.date;
             pi (Printf.sprintf "%s.stats.activity[%d].steps" tag i) a.steps)
           s.activity;
         pf (tag ^ ".stats.range_from") s.range_from_ms;
         pf (tag ^ ".stats.range_to") s.range_to_ms
     | None -> p (tag ^ ".stats_input") "none");
    pb (tag ^ ".update_remote") d.update_remote;
    pi (tag ^ ".keybinds#") (List.length d.keybinds);
    List.iteri
      (fun i (name, keys) ->
        p (Printf.sprintf "%s.keybinds[%d]" tag i)
          (name ^ "=" ^ String.concat "," keys))
      d.keybinds;
    pi (tag ^ ".leader_timeout_ms") d.leader_timeout_ms;
    p (tag ^ ".cursor_style") d.cursor_style;
    pb (tag ^ ".cursor_blinking") d.cursor_blinking;
    pls (tag ^ ".diff_branches") d.diff_branches;
    (match d.diff_branch_search "feat" with
     | Ok branches -> pls (tag ^ ".branch_search.feat") branches
     | Error e -> p (tag ^ ".branch_search.feat") ("error:" ^ e));
    (match d.diff_branch_search "missing" with
     | Ok branches -> pls (tag ^ ".branch_search.missing") branches
     | Error e -> p (tag ^ ".branch_search.missing") ("error:" ^ e));
    pi (tag ^ ".plugin_slot_texts#") (List.length d.plugin_slot_texts);
    List.iteri
      (fun i (placement, path, text) ->
        p (Printf.sprintf "%s.plugin_slot_texts[%d]" tag i)
          (placement ^ "|" ^ path ^ "|" ^ text))
      d.plugin_slot_texts;
    (match d.plugin_panel with
     | Some (plugin, name, presentation) ->
         p (tag ^ ".plugin_panel")
           (plugin ^ "|" ^ name ^ "|" ^ presentation)
     | None -> p (tag ^ ".plugin_panel") "none");
    po (tag ^ ".diff_base") d.diff_base
  in
  pdata "default_data" S.default_data;
  let custom =
    { S.default_data with
      home = "/home/u";
      open_sessions =
        [ { S.session_id = "s1"; title = "T"; directory = "/home/u/alpha";
            project_name = Some "Alpha";
            project_canonical = Some "/home/u/alpha";
            updated_ms = now; attention = true; running = true;
            in_tab = false; parent_id = None; archived = false } ];
      open_projects =
        [ { S.project_id = Some "p1"; canonical = "/home/u/alpha";
            name = Some "Alpha"; vcs_git = true } ];
      open_worktrees = [ ("p1", [ "/home/u/alpha"; "/home/u/alpha-wt" ]) ];
      open_matched_id = Some "s1";
      workspace_roots =
        [ { Worktree.directory = "/home/u/alpha"; strategy = Some "git" } ];
      workspace_sessions =
        [ { Worktree.session_id = "s1"; parent_id = None;
            project_id = "p1"; directory = "/home/u/alpha/sub";
            workspace_id = Some "ws1"; subpath = Some "sub" } ];
      workspace_project_id = "p1";
      workspace_current_directory = Some "/home/u/alpha";
      workspace_load = S.Workspaces_failed "nope";
      highlights_version = "2.5.1";
      highlights_items =
        [ { S.highlight_title = "H"; body = "B `code`" } ];
      pair_load =
        S.Pair_loaded
          { S.links = [ "http://localhost/auth/connect/x" ];
            localhost = Some "http://localhost/auth/connect/x";
            minutes = 10; loopback = true };
      update_state = S.Update_available_version "2.6.0";
      experiments_config = [ ("new-designs", false) ];
      session_scrollbar = true;
      mouse_enabled = false;
      session_thinking_show = true;
      session_grouping_auto = false;
      session_verbosity = "high";
      session_markdown_source = true;
      session_tps = false;
      experiments_flag_enabled = (fun f -> f = "rich_media");
      experiments_flag_source_env = (fun _ -> true);
      stash_entries =
        [ { S.stash_id = "st1"; text = "prompt"; timestamp_ms = now } ];
      images = [ { S.uri = "file:///a.png"; mention = Some "@a.png" } ];
      shell_view =
        Some
          { S.shell_command = "ls"; shell_status = S.Shell_running;
            shell_output = Some "out"; shell_omitted = true;
            shell_error = Some "err" };
      error_details =
        Some
          { S.error_title = "E"; source = None; error = "boom";
            context = None; diagnostic_ref = Some "r1" };
      diff_lines = [ "+added"; "-removed" ];
      plugin_lines = [ "plugin-a" ];
      stats_lines = [ "stats" ];
      terminal_lines = [ "$ ls" ];
      diff_files =
        [ { Tui_feature.file = "a.ml"; patch = "@@ -1 +1 @@";
            additions = 1; deletions = 1; status = "modified" } ];
      diff_source = "committed";
      diff_source_detail = Some "HEAD~1";
      diff_loading = true;
      plugin_entries =
        [ { Tui_feature.key = "k1"; runtime = `Tui; internal = false;
            id = Some "plug"; target = "sidebar"; status = "active";
            error = None; error_ref = None; version = Some "1.0";
            outdated = true; updating = false; local = true;
            package_target = Some "plug@1.0" } ];
      stats_input =
        Some
          { Tui_feature.tokens = 12345.5; streak = 7; active_days = 30;
            sessions = 42;
            activity =
              [ { Stats_debug.date = "2026-12-21"; steps = 100 } ];
            range_from_ms = 1000.; range_to_ms = 2000. };
      update_remote = true;
      leader_timeout_ms = 500;
      cursor_style = "line";
      cursor_blinking = false;
      diff_branches = [ "main"; "feat/x" ];
      diff_branch_search =
        (fun q ->
          if q = "feat" then Ok [ "feat/x"; "feat/y" ]
          else Error "no branches");
      plugin_slot_texts = [ ("sidebar", "/p", "hello") ];
      plugin_panel = Some ("plug", "panel", "overlay");
      diff_base = Some "main" }
  in
  pdata "custom_data" custom

  ;
  (* ---- AE10 harness expansion (edge coverage; tags ae10) ---- *)
  List.iteri
    (fun i text ->
      let store =
        S.go_upsell_store_of_json
          (Json.Object [ ("lastSeenAt", Json.Number text) ])
      in
      (match store.last_seen_at with
       | Some v -> pf (Printf.sprintf "ae10.go_store_of[%d].last" i) v
       | None -> p (Printf.sprintf "ae10.go_store_of[%d].last" i) "-");
      pb (Printf.sprintf "ae10.go_store_of[%d].dont" i) store.dont_show)
    [
      "0.123456789012345678901234567890";
      "123456789012345678901234567890";
      "1.7976931348623157e308";
      "2.2250738585072014e-308";
      "5e-324";
      "0.30000000000000004";
      "9007199254740993";
      "1e400";
      "-1e400";
      "1e-400";
      "0x1.fffffffffffffp1023";
      "0x1p-1074";
      "nan";
      "inf";
      "-inf";
      "+1.5";
      ".5";
      "5.";
      " 1.5";
      "\t1.5";
      "1.5 ";
      "-nan";
      "1_000.5";
      "0x10";
      "0x1.8";
      "2.4703282292062327e-324";
      "2.4703282292062328e-324";
      "4.9406564584124654e-324";
      "1.7976931348623159e308";
      "2.2250738585072009e-308";
      "0.1";
      "3.141592653589793238462643383279";
      "1e23";
      "123456789.123456789";
      "5e-325";
      "2.5e-324";
      "0x0.0000000000001p-1022";
      "9007199254740993.0";
      "1e999999999999999999";
      "1e-999999999999999999";
      "0e999999999";
      "-0.0e-999";
      "0x1p1024";
      "0x1p-1075";
      "0x1.00000000000008p0";
      "0x1.0000000000000800000000000000001p0";
      "1e";
      ".";
      "0x";
      "1.5x";
      "";
      "infinity";
      "  inf";
      "1234567890123456789012345678901234567890e-20";
      "0.00000123456789012345678901234567890";
      "2.2250738585072011e-308";
      "-2.2250738585072014e-308";
      "5.e2";
      ".5e2";
      "1_0e1_0";
      "_1.5";
      "1__5";
      "i_nf";
      "0_x1p4";
      "-_1.5" ];
  List.iteri
    (fun i value ->
      let json =
        S.go_upsell_store_to_json
          { S.last_seen_at = Some value; dont_show = false }
      in
      p (Printf.sprintf "ae10.go_store_json[%d]" i)
        (match json with
         | Json.Object fields ->
             String.concat ","
               (List.map
                  (fun (k, v) ->
                    k ^ "="
                    ^ match v with
                      | Json.Number n -> n
                      | Json.Bool b -> if b then "true" else "false"
                      | _ -> "?")
                  fields)
         | _ -> "not-object"))
    [
      1e21;
      1234567890123456789.;
      9007199254740994.;
      0.5;
      1.5;
      2.5;
      -0.5;
      infinity;
      nan;
      neg_infinity;
      -0.;
      1.7976931348623157e308;
      5e-324;
      4503599627370496.5;
      2251799813685248.5;
      2251799813685249.5;
      -1e21;
      999999999999999999999.;
      123.456;
      -123.5;
      -122.5;
      0.49999999999999994;
      1000000000000000.5;
      9007199254740992.;
      18014398509481984.;
      1.5e300 ];
  List.iter
    (fun (tz, off, mi, ms) ->
      Unix.putenv "TZ" tz;
      p (Printf.sprintf "ae10.reset[%d,%d]" off mi) (S.format_reset_time ms))
    [
      ("XXX12", -720, 0, 0.);
      ("XXX12", -720, 1, 86399999.);
      ("XXX12", -720, 2, 86400000.);
      ("XXX12", -720, 3, -1.);
      ("XXX12", -720, 4, -86400000.);
      ("XXX12", -720, 5, 3599999.9);
      ("XXX12", -720, 6, 86399999.999);
      ("XXX12", -720, 7, -0.5);
      ("XXX12", -720, 8, 43200000.5);
      ("XXX12", -720, 9, 1700000000000.);
      ("XXX9:30", -570, 0, 0.);
      ("XXX9:30", -570, 1, 86399999.);
      ("XXX9:30", -570, 2, 86400000.);
      ("XXX9:30", -570, 3, -1.);
      ("XXX9:30", -570, 4, -86400000.);
      ("XXX9:30", -570, 5, 3599999.9);
      ("XXX9:30", -570, 6, 86399999.999);
      ("XXX9:30", -570, 7, -0.5);
      ("XXX9:30", -570, 8, 43200000.5);
      ("XXX9:30", -570, 9, 1700000000000.);
      ("XXX5:45", -345, 0, 0.);
      ("XXX5:45", -345, 1, 86399999.);
      ("XXX5:45", -345, 2, 86400000.);
      ("XXX5:45", -345, 3, -1.);
      ("XXX5:45", -345, 4, -86400000.);
      ("XXX5:45", -345, 5, 3599999.9);
      ("XXX5:45", -345, 6, 86399999.999);
      ("XXX5:45", -345, 7, -0.5);
      ("XXX5:45", -345, 8, 43200000.5);
      ("XXX5:45", -345, 9, 1700000000000.);
      ("XXX-5:45", 345, 0, 0.);
      ("XXX-5:45", 345, 1, 86399999.);
      ("XXX-5:45", 345, 2, 86400000.);
      ("XXX-5:45", 345, 3, -1.);
      ("XXX-5:45", 345, 4, -86400000.);
      ("XXX-5:45", 345, 5, 3599999.9);
      ("XXX-5:45", 345, 6, 86399999.999);
      ("XXX-5:45", 345, 7, -0.5);
      ("XXX-5:45", 345, 8, 43200000.5);
      ("XXX-5:45", 345, 9, 1700000000000.);
      ("XXX-9:30", 570, 0, 0.);
      ("XXX-9:30", 570, 1, 86399999.);
      ("XXX-9:30", 570, 2, 86400000.);
      ("XXX-9:30", 570, 3, -1.);
      ("XXX-9:30", 570, 4, -86400000.);
      ("XXX-9:30", 570, 5, 3599999.9);
      ("XXX-9:30", 570, 6, 86399999.999);
      ("XXX-9:30", 570, 7, -0.5);
      ("XXX-9:30", 570, 8, 43200000.5);
      ("XXX-9:30", 570, 9, 1700000000000.);
      ("XXX-12:45", 765, 0, 0.);
      ("XXX-12:45", 765, 1, 86399999.);
      ("XXX-12:45", 765, 2, 86400000.);
      ("XXX-12:45", 765, 3, -1.);
      ("XXX-12:45", 765, 4, -86400000.);
      ("XXX-12:45", 765, 5, 3599999.9);
      ("XXX-12:45", 765, 6, 86399999.999);
      ("XXX-12:45", 765, 7, -0.5);
      ("XXX-12:45", 765, 8, 43200000.5);
      ("XXX-12:45", 765, 9, 1700000000000.);
      ("XXX-14", 840, 0, 0.);
      ("XXX-14", 840, 1, 86399999.);
      ("XXX-14", 840, 2, 86400000.);
      ("XXX-14", 840, 3, -1.);
      ("XXX-14", 840, 4, -86400000.);
      ("XXX-14", 840, 5, 3599999.9);
      ("XXX-14", 840, 6, 86399999.999);
      ("XXX-14", 840, 7, -0.5);
      ("XXX-14", 840, 8, 43200000.5);
      ("XXX-14", 840, 9, 1700000000000.) ];
  Unix.putenv "TZ" "XXX12";
  p "ae10.reset[-720,10]" (S.format_reset_time (-60000.5));
  p "ae10.reset[-720,11]" (S.format_reset_time (-86400001.));
  Unix.putenv "TZ" "XXX9:30";
  p "ae10.reset[-570,10]" (S.format_reset_time (-60000.5));
  p "ae10.reset[-570,11]" (S.format_reset_time (-86400001.));
  Unix.putenv "TZ" "XXX5:45";
  p "ae10.reset[-345,10]" (S.format_reset_time (-60000.5));
  p "ae10.reset[-345,11]" (S.format_reset_time (-86400001.));
  Unix.putenv "TZ" "XXX-5:45";
  p "ae10.reset[345,10]" (S.format_reset_time (-60000.5));
  p "ae10.reset[345,11]" (S.format_reset_time (-86400001.));
  Unix.putenv "TZ" "XXX-9:30";
  p "ae10.reset[570,10]" (S.format_reset_time (-60000.5));
  p "ae10.reset[570,11]" (S.format_reset_time (-86400001.));
  Unix.putenv "TZ" "XXX-12:45";
  p "ae10.reset[765,10]" (S.format_reset_time (-60000.5));
  p "ae10.reset[765,11]" (S.format_reset_time (-86400001.));
  Unix.putenv "TZ" "XXX-14";
  p "ae10.reset[840,10]" (S.format_reset_time (-60000.5));
  p "ae10.reset[840,11]" (S.format_reset_time (-86400001.));
  Unix.putenv "TZ" "UTC0";
  List.iteri
    (fun i (width, position, duration) ->
      pi (Printf.sprintf "ae10.seek[%d]" i)
        (S.media_seek_head ~width ~position ~duration))
    [
      (0, 50., 100.);
      (1, 50., 100.);
      (2, 50., 100.);
      (2, 100., 100.);
      (2, 0., 100.);
      (3, 25., 100.);
      (3, 75., 100.);
      (20, 50., 0.);
      (20, 50., -100.);
      (20, 50., infinity);
      (20, infinity, 100.);
      (20, infinity, infinity);
      (20, neg_infinity, 100.);
      (20, 50., nan);
      (20, nan, 100.);
      (20, 1e308, 1e308);
      (20, 150., 100.);
      (2, 5e-324, 5e-324);
      (20, 0., 5e-324);
      (20, -5., -100.);
      (1000000, 50., 100.) ];
  List.iteri
    (fun i (width, height, aspect) ->
      pi (Printf.sprintf "ae10.pip_height[%d]" i)
        (S.media_pip_video_height ~width ~height ?aspect ()))
    [
      (48, 40, Some 0.);
      (48, 40, Some (-1.));
      (48, 40, Some infinity);
      (48, 40, Some nan);
      (48, 40, Some 5e-324);
      (48, 40, Some 1e308);
      (0, 40, None);
      (1, 1, None);
      (2, 2, None);
      (0, 0, Some 0.);
      (48, 0, None);
      (48, 1, None);
      (48, -10, None);
      (-48, 40, None);
      (48, 40, Some 0.001);
      (3, 100, Some 100.) ];
  List.iteri
    (fun i (width, height, pip_width, video_height, moved) ->
      let left, top =
        S.media_pip_place ~width ~height ~pip_width ~video_height ?moved ()
      in
      p (Printf.sprintf "ae10.pip_place[%d]" i)
        (Printf.sprintf "%d,%d" left top))
    [
      (0, 0, 48, 14, None);
      (5, 5, 48, 14, None);
      (5, 5, 2, 2, None);
      (2, 2, 2, 2, Some (0, 0));
      (10, 10, 48, 14, Some (3, 3));
      (0, 5, 0, 0, None);
      (5, 0, 0, 0, None) ];
  List.iter
    (fun width ->
      pi (Printf.sprintf "ae10.pip_width[%d]" width)
        (S.media_pip_width ~width))
    [0; 1; 2; 3; 5; -1; -100; 71; 72; 73; 143; 144; 145 ];
  pb "ae10.show_total[0,false]" (S.media_show_total ~bar_width:0 ~total:"1:00" ~gap:2 ~shown:false);
  pb "ae10.show_total[0,true]" (S.media_show_total ~bar_width:0 ~total:"1:00" ~gap:2 ~shown:true);
  pb "ae10.show_total[1,false]" (S.media_show_total ~bar_width:1 ~total:"1:00" ~gap:2 ~shown:false);
  pb "ae10.show_total[1,true]" (S.media_show_total ~bar_width:1 ~total:"1:00" ~gap:2 ~shown:true);
  pb "ae10.show_total[2,false]" (S.media_show_total ~bar_width:2 ~total:"1:00" ~gap:2 ~shown:false);
  pb "ae10.show_total[2,true]" (S.media_show_total ~bar_width:2 ~total:"1:00" ~gap:2 ~shown:true);
  pb "ae10.show_total[3,false]" (S.media_show_total ~bar_width:3 ~total:"1:00" ~gap:2 ~shown:false);
  pb "ae10.show_total[3,true]" (S.media_show_total ~bar_width:3 ~total:"1:00" ~gap:2 ~shown:true);
  pb "ae10.show_total[4,false]" (S.media_show_total ~bar_width:4 ~total:"1:00" ~gap:2 ~shown:false);
  pb "ae10.show_total[4,true]" (S.media_show_total ~bar_width:4 ~total:"1:00" ~gap:2 ~shown:true);
  pb "ae10.show_total[5,false]" (S.media_show_total ~bar_width:5 ~total:"1:00" ~gap:2 ~shown:false);
  pb "ae10.show_total[5,true]" (S.media_show_total ~bar_width:5 ~total:"1:00" ~gap:2 ~shown:true);
  List.iteri
    (fun i (width, count, index) ->
      let card, first, shown = S.media_strip ~width ~count ~index in
      p (Printf.sprintf "ae10.media_strip[%d]" i)
        (Printf.sprintf "%d,%d,%d" card first shown))
    [(0, 5, 0); (1, 5, 0); (2, 5, 2); (5, 0, 0); (2, 1, 0) ];
  let ae10_pqueue_summary tag (q : S.toast_queue) =
    (match q.current with
     | Some t -> p (tag ^ ".current") t.message
     | None -> p (tag ^ ".current") "none");
    pi (tag ^ ".pending") (S.toast_pending q);
    p (tag ^ ".queue")
      (String.concat "," (List.map (fun (t : S.toast) -> t.message) q.queue));
    pb (tag ^ ".paused") q.paused;
    pi (tag ^ ".remaining") q.remaining_ms;
    pf (tag ^ ".started") q.started_at_ms
  in
  let ae10_poverlay tag width q =
    match S.toast_overlay ~width q with
    | Some (row, col, lines) ->
        pi (tag ^ ".row") row;
        pi (tag ^ ".col") col;
        pls (tag ^ ".lines") lines
    | None -> p tag "none"
  in
  let q =
    S.toast_show ~now_ms:0. S.toast_empty
      (S.toast_make ~variant:S.Toast_info "first")
  in
  let q = S.toast_pause ~now_ms:100. q in
  let q = ref q in
  for i = 1 to 50 do
    q :=
      S.toast_show ~now_ms:(float_of_int (100 + i)) !q
        (S.toast_make ~duration_ms:1000 ~variant:S.Toast_info
           ("t" ^ string_of_int i))
  done;
  ae10_pqueue_summary "ae10.toast.many" !q;
  ae10_poverlay "ae10.overlay.many80" 80 !q;
  q := S.toast_dismiss ~now_ms:1000. !q;
  ae10_pqueue_summary "ae10.toast.dismiss1" !q;
  for i = 0 to 23 do
    q := S.toast_dismiss ~now_ms:(float_of_int (2000 + i)) !q
  done;
  ae10_pqueue_summary "ae10.toast.dismiss25" !q;
  for i = 0 to 24 do
    q := S.toast_dismiss ~now_ms:(float_of_int (3000 + i)) !q
  done;
  ae10_pqueue_summary "ae10.toast.dismiss50" !q;
  q := S.toast_dismiss ~now_ms:4000. !q;
  ae10_pqueue_summary "ae10.toast.dismiss51" !q;
  let toast_a =
    S.toast_make ~title:"Saved" ~action_label:"undo"
      ~variant:S.Toast_success "File saved"
  in
  let toast_b = S.toast_error "Something failed" in
  let toast_c =
    S.toast_make ~duration_ms:2000 ~variant:S.Toast_info "FYI"
  in
  let q2 = S.toast_show ~now_ms:0. S.toast_empty toast_a in
  let q2 = S.toast_pause ~now_ms:10. q2 in
  let q2 = S.toast_show ~now_ms:20. q2 toast_b in
  let q2 = S.toast_show ~now_ms:30. q2 toast_c in
  ae10_pqueue_summary "ae10.toast.coalesce0" q2;
  let q2 =
    S.toast_show ~now_ms:40. q2
      (S.toast_make ~title:"Saved" ~duration_ms:9000 ~action_label:"undo"
         ~variant:S.Toast_success "File saved")
  in
  ae10_pqueue_summary "ae10.toast.coalesce_current" q2;
  let q2 = S.toast_show ~now_ms:50. q2 toast_b in
  ae10_pqueue_summary "ae10.toast.coalesce_queued" q2;
  let q2 = S.toast_show ~now_ms:60. q2 toast_c in
  ae10_pqueue_summary "ae10.toast.coalesce_queued2" q2;
  let q3 =
    S.toast_show ~now_ms:1000. S.toast_empty
      (S.toast_make ~variant:S.Toast_info "timed")
  in
  let qp_early = S.toast_pause ~now_ms:500. q3 in
  ae10_pqueue_summary "ae10.toast.pause_early" qp_early;
  ae10_pqueue_summary "ae10.toast.pause_late"
    (S.toast_pause ~now_ms:999999. q3);
  let qr = S.toast_resume ~now_ms:10000. qp_early in
  pb "ae10.toast_expired.before" (S.toast_expired ~now_ms:15499.999 qr);
  pb "ae10.toast_expired.at" (S.toast_expired ~now_ms:15500. qr);
  let qo =
    S.toast_show ~now_ms:0. S.toast_empty
      (S.toast_make ~title:"Saved" ~action_label:"undo"
         ~variant:S.Toast_success "File saved")
  in
  for w = 0 to 16 do
    ae10_poverlay (Printf.sprintf "ae10.overlay.w%d" w) w qo
  done;
  List.iter
    (fun w ->
      pls (Printf.sprintf "ae10.overlay_toast.w%d" w)
        (S.overlay_toast ~width:w qo
           [ "line0"; "line1 content here"; "line2"; "line3"; "line4";
             "line5"; "line6" ]))
    [ 0; 1; 2; 5; 13; 14 ];
  let ae10_entries =
    [ { S.stash_id = "a1"; text = "alpha one";
        timestamp_ms = now -. 60_000. };
      { S.stash_id = "a2"; text = "alpha two\nsecond";
        timestamp_ms = now -. 60_000. };
      { S.stash_id = "a3"; text = "alpha three";
        timestamp_ms = now -. 60_000. };
      { S.stash_id = "b1"; text = "older";
        timestamp_ms = now -. 3_600_000. };
      { S.stash_id = "c1"; text = "alpha four";
        timestamp_ms = now -. 60_000. } ]
  in
  pdialog "ae10.stash_dialog.tie"
    (S.stash_dialog ~now_ms:now
       ~datetime:(fun ts -> Printf.sprintf "DT%g" ts)
       ~to_delete:None ae10_entries);
  pdialog "ae10.stash_dialog.tie_deleting"
    (S.stash_dialog ~now_ms:now
       ~datetime:(fun ts -> Printf.sprintf "DT%g" ts)
       ~to_delete:(Some "a2") ae10_entries);
  List.iteri
    (fun i delta ->
      p (Printf.sprintf "ae10.stash_relative[%d]" i)
        (S.stash_relative_time ~now_ms:now
           ~datetime:(fun ts -> Printf.sprintf "DT%g" ts)
           (now -. delta)))
    [ -86_400_000.; -3_600_000.; -60_000.; 59_999.; 3_599_999.;
      86_399_999.; 604_799_999. ];
  let ae10_bindings =
    [ { Worktree.session_id = "s1"; parent_id = None; project_id = "p1";
        directory = "/home/u/alpha/sub/dir"; workspace_id = None;
        subpath = Some "sub/dir" };
      { Worktree.session_id = "s2"; parent_id = None; project_id = "p1";
        directory = "/srv/aaaa/x"; workspace_id = None;
        subpath = Some "x" };
      { Worktree.session_id = "s3"; parent_id = None; project_id = "p1";
        directory = "\\home\\u\\alpha\\sub"; workspace_id = None;
        subpath = Some "sub" } ]
  in
  let ae10_roots1 =
    [ { Worktree.directory = "/home/u/alpha"; strategy = Some "git" };
      { Worktree.directory = "\\home\\u\\alpha"; strategy = Some "git" };
      { Worktree.directory = "/srv/aaaa"; strategy = None };
      { Worktree.directory = "/srv/bbbb"; strategy = None };
      { Worktree.directory = "/srv/cccc"; strategy = Some "git" } ]
  in
  pdialog "ae10.workspaces_dialog.slash_first"
    (S.workspaces_dialog ~roots:ae10_roots1
       ~current_directory:(Some "/home/u/alpha/sub/dir")
       ~sessions:ae10_bindings ~project_id:"p1" ~home:"/home/u"
       ~to_delete:None ~removing:None ());
  let ae10_roots2 =
    [ { Worktree.directory = "\\home\\u\\alpha"; strategy = Some "git" };
      { Worktree.directory = "/home/u/alpha"; strategy = Some "git" };
      { Worktree.directory = "/srv/aaaa"; strategy = None };
      { Worktree.directory = "/srv/bbbb"; strategy = None };
      { Worktree.directory = "/srv/cccc"; strategy = Some "git" } ]
  in
  pdialog "ae10.workspaces_dialog.backslash_first"
    (S.workspaces_dialog ~roots:ae10_roots2
       ~current_directory:(Some "/home/u/alpha/sub/dir")
       ~sessions:ae10_bindings ~project_id:"p1" ~home:"/home/u"
       ~to_delete:None ~removing:None ());
  pdialog "ae10.workspaces_dialog.equal_unowned"
    (S.workspaces_dialog
       ~roots:
         [ { Worktree.directory = "/srv/bbbb"; strategy = None };
           { Worktree.directory = "/srv/aaaa"; strategy = None };
           { Worktree.directory = "/srv/cccc"; strategy = None } ]
       ~current_directory:None ~sessions:[] ~project_id:"p1"
       ~home:"/home/u" ~to_delete:None ~removing:None ())

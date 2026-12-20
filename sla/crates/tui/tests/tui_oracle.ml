(* Differential oracle for sla/crates/tui: drives the real
   lib/tui.ml with real lib/tui_theme.ml and lib/tui_util.ml.
   Unported dependencies are face stubs (message_stub.ml,
   session_stub.ml, notty_unix_stub.ml). Host injection:
   HOME=/tmp/tui_home (script), git tree under
   /tmp/tui_oracle_root built below and mirrored as TuFsEntry
   values in the harness, TUI_WINSIZE/COLUMNS/LINES env modes,
   stdin for the runlines mode, a pty for runtty. Prints one
   fact per line; the SLA harness prints the same lines. *)

let esc s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if code >= 32 && code < 127 && c <> '\\' && c <> '|' then
        Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "\\x%02x" code))
    s;
  Buffer.contents buf

let b01 b = if b then "1" else "0"
let opt_s = function None -> "-" | Some s -> esc s
let out tag value = Printf.printf "%s|%s\n" tag value
let outs tag s = out tag (esc s)
let outi tag n = out tag (string_of_int n)
let outl tag lines =
  outi (tag ^ "#") (List.length lines);
  List.iteri (fun i l -> outs (Printf.sprintf "%s.%d" tag i) l) lines

let color_s (c : Tui_theme.color) =
  Printf.sprintf "%d,%d,%d,%d" c.r c.g c.b c.a

let root = "/tmp/tui_oracle_root"
let home = "/tmp/tui_home"

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let mkdir_p path =
  ignore (Sys.command ("mkdir -p " ^ Filename.quote path))

let setup_fs () =
  ignore (Sys.command ("rm -rf " ^ Filename.quote root));
  mkdir_p (root ^ "/repo/.git");
  write_file (root ^ "/repo/.git/HEAD") "ref: refs/heads/main\n";
  mkdir_p (root ^ "/repo/sub/deep");
  mkdir_p (root ^ "/detached/.git");
  write_file (root ^ "/detached/.git/HEAD")
    "0123456789abcdef0123456789abcdef01234567\n";
  mkdir_p (root ^ "/emptyhead/.git");
  write_file (root ^ "/emptyhead/.git/HEAD") "";
  mkdir_p (root ^ "/nonl/.git");
  write_file (root ^ "/nonl/.git/HEAD") "ref: refs/heads/feature/x";
  mkdir_p (root ^ "/crlf/.git");
  write_file (root ^ "/crlf/.git/HEAD") "ref: refs/heads/crlf-branch\r\n";
  mkdir_p (root ^ "/bare/.git");
  write_file (root ^ "/bare/.git/HEAD") "ref: refs/heads/\n";
  mkdir_p (root ^ "/tag/.git");
  write_file (root ^ "/tag/.git/HEAD") "ref: refs/tags/v1\n";
  mkdir_p (root ^ "/wt");
  mkdir_p (root ^ "/wt-gitdir");
  write_file (root ^ "/wt-gitdir/HEAD") "ref: refs/heads/wt-branch\n";
  write_file (root ^ "/wt/.git") ("gitdir: " ^ root ^ "/wt-gitdir\n");
  mkdir_p (root ^ "/wtrel");
  mkdir_p (root ^ "/wtrel/realgit");
  write_file (root ^ "/wtrel/realgit/HEAD") "ref: refs/heads/rel-branch\n";
  write_file (root ^ "/wtrel/.git") "gitdir: realgit\n";
  mkdir_p (root ^ "/wtbad");
  write_file (root ^ "/wtbad/.git") "gitdir:relative-no-space\n";
  mkdir_p (root ^ "/wtempty");
  write_file (root ^ "/wtempty/.git") "";
  mkdir_p (root ^ "/wtmissing");
  write_file (root ^ "/wtmissing/.git")
    ("gitdir: " ^ root ^ "/no-such-gitdir\n");
  mkdir_p (root ^ "/rel/.git");
  write_file (root ^ "/rel/.git/HEAD") "ref: refs/heads/relcwd\n";
  (* deep walk: .git 40 levels up from the leaf *)
  let deep = ref (root ^ "/deep") in
  mkdir_p (!deep ^ "/.git");
  write_file (!deep ^ "/.git/HEAD") "ref: refs/heads/deep-branch\n";
  for i = 1 to 40 do
    deep := !deep ^ "/d" ^ string_of_int i
  done;
  mkdir_p !deep;
  (* boundary: .git exactly 33 levels up (depth 33 > 32 stops) *)
  let deep33 = ref (root ^ "/deep33") in
  mkdir_p (!deep33 ^ "/.git");
  write_file (!deep33 ^ "/.git/HEAD") "ref: refs/heads/deep33\n";
  for i = 1 to 33 do
    deep33 := !deep33 ^ "/d" ^ string_of_int i
  done;
  mkdir_p !deep33;
  Unix.chdir root

let deep_path base n =
  let p = ref (root ^ "/" ^ base) in
  for i = 1 to n do
    p := !p ^ "/d" ^ string_of_int i
  done;
  !p

let tokens i o r cr cw : Message.tokens =
  {
    Message.input = i;
    output = o;
    reasoning = r;
    cache_read = cr;
    cache_write = cw;
  }

let user text = Message.User { text }
let asst text tok = Message.Assistant { text; tokens = tok }
let sess msgs = Session.make msgs

let mk ?(agent = "build") ?(model = "") ?(provider = "")
    ?(model_label = "") ?(provider_label = "") ?variant
    ?(directory = "") ?(theme = Tui_theme.default)
    ?(color_enabled = true) ?(thinking_show = false)
    ?(session_grouping_auto = true) ?(session_verbosity = "low")
    ?(session_markdown_source = false) ?(tps_show = true)
    ?agent_color_override ?agent_index ?(auto = false) ?context_limit
    ?(input = "") ?(mode = Tui.Normal) ?(placeholder_index = 0) msgs =
  let state =
    Tui.create ~agent ~model ~provider ~model_label ~provider_label
      ?variant ~directory ~theme ~color_enabled ~thinking_show
      ~session_grouping_auto ~session_verbosity
      ~session_markdown_source ~tps_show ?agent_color_override
      ?agent_index ~auto ?context_limit (sess msgs)
  in
  { state with Tui.input; mode; placeholder_index }

let state_s (s : Tui.state) =
  Printf.sprintf "%s|%s|%d|%d|%s" (esc s.Tui.input)
    (match s.Tui.mode with Tui.Normal -> "normal" | Tui.Shell -> "shell")
    s.Tui.placeholder_index (Session.count s.Tui.session)
    (match List.rev (Session.history s.Tui.session) with
     | [] -> "-"
     | m :: _ -> Message.type_name m ^ ":" ^ esc (Message.text_of m))

let raised_s f =
  try "ok:" ^ f ()
  with
  | Invalid_argument _ -> "raised:invalid"
  | Failure _ -> "raised:failure"
  | Not_found -> "raised:notfound"
  | Division_by_zero -> "raised:divzero"

let main_section () =
  setup_fs ();
  (* constants *)
  outl "normal_placeholders" Tui.normal_placeholders;
  outl "shell_placeholders" Tui.shell_placeholders;
  outs "footer_hints" Tui.footer_hints;
  List.iter
    (fun w ->
      outs (Printf.sprintf "shell_hints.%d" w) (Tui.shell_footer_hints w))
    [ -5; 0; 1; 43; 44; 45; 200 ];
  (* placeholder_text *)
  List.iter
    (fun mode ->
      List.iter
        (fun idx ->
          let s = mk ~mode ~placeholder_index:idx [] in
          out
            (Printf.sprintf "placeholder.%s.%d"
               (match mode with Tui.Normal -> "n" | Tui.Shell -> "s")
               idx)
            (raised_s (fun () -> esc (Tui.placeholder_text s))))
        [ 0; 1; 2; 3; 4; 99; 1000; -1; -3; -1000 ])
    [ Tui.Normal; Tui.Shell ];
  (* titlecase / agent_label *)
  List.iteri
    (fun i s -> outs (Printf.sprintf "titlecase.%d" i) (Tui.titlecase s))
    [
      ""; "build"; "my agent"; "a_b c-d"; "2fast 4u";
      "h\195\169llo w\195\182rld"; "ALL CAPS"; "a.b_c"; " x"; "_x";
      "9lives"; "a\tb\nc"; "foo-bar_baz qux"; "...dots"; "a1b2";
    ];
  (* labels + metadata_line matrix *)
  let meta_cases =
    [
      mk [];
      mk ~mode:Tui.Shell [];
      mk ~agent:"plan" ~model:"big-pickle" ~provider:"opencode" [];
      mk ~agent:"my agent" ~model:"m" [];
      mk ~model:"m" ~provider:"p" ~model_label:"Big Pickle"
        ~provider_label:"OpenCode" [];
      mk ~model:"m" ~provider:"p" ~variant:"high" [];
      mk ~variant:"low" [];
      mk ~auto:true ~model:"m" ~provider:"p" ~variant:"max" [];
      mk ~auto:true [];
      mk ~agent:"" ~model:"m" [];
      mk ~model_label:"Only Label" [];
      mk ~provider:"p" ~provider_label:"Prov" [];
    ]
  in
  List.iteri
    (fun i s ->
      outs (Printf.sprintf "agent_label.%d" i) (Tui.agent_label s);
      outs (Printf.sprintf "model_label.%d" i) (Tui.model_label s);
      outs (Printf.sprintf "provider_label.%d" i) (Tui.provider_label s);
      outs (Printf.sprintf "metadata.%d" i) (Tui.metadata_line s);
      outs (Printf.sprintf "metadata_seg.%d" i) (Tui.metadata_segments s);
      outs (Printf.sprintf "metadata_seg_nc.%d" i)
        (Tui.metadata_segments ~color:false s))
    meta_cases;
  let light_meta =
    mk ~theme:Tui_theme.opencode_light ~model:"m" ~provider:"p"
      ~variant:"v" ~auto:true []
  in
  outs "metadata_seg.light" (Tui.metadata_segments light_meta);
  outs "metadata_seg.shell"
    (Tui.metadata_segments (mk ~mode:Tui.Shell []));
  outs "metadata_seg.shell_light"
    (Tui.metadata_segments
       (mk ~mode:Tui.Shell ~theme:Tui_theme.opencode_light []));
  (* create defaults / fields *)
  let created = Tui.create (sess []) in
  out "create.default"
    (Printf.sprintf "%s|%s|%s|%s|%s|%s|%s|%s|%s|%d|%s|%s|%s|%s|%s|%s"
       (esc created.Tui.agent) (esc created.Tui.model)
       (esc created.Tui.provider) (esc created.Tui.input)
       (match created.Tui.mode with Tui.Normal -> "normal" | _ -> "shell")
       (b01 created.Tui.color_enabled)
       (b01 created.Tui.thinking_show)
       (b01 created.Tui.session_grouping_auto)
       (esc created.Tui.session_verbosity) created.Tui.agent_index
       (b01 created.Tui.session_markdown_source)
       (b01 created.Tui.tps_show) (b01 created.Tui.auto)
       (opt_s created.Tui.variant)
       (opt_s created.Tui.agent_color_override)
       (match created.Tui.context_limit with
        | None -> "-"
        | Some n -> string_of_int n));
  out "create.placeholder_range"
    (b01
       (created.Tui.placeholder_index >= 0
       && created.Tui.placeholder_index < 1000));
  List.iter
    (fun (agent, idx) ->
      let s =
        Tui.create ~agent ?agent_index:idx (sess [])
      in
      outi
        (Printf.sprintf "create.agent_index.%s.%s" agent
           (match idx with None -> "-" | Some n -> string_of_int n))
        s.Tui.agent_index)
    [
      ("build", None); ("plan", None); ("other", None);
      ("plan", Some 7); ("build", Some (-2));
    ];
  let created_full =
    Tui.create ~agent:"plan" ~model:"m" ~provider:"p"
      ~model_label:"ML" ~provider_label:"PL" ~variant:"v"
      ~directory:"/tmp/x" ~color_enabled:false ~thinking_show:true
      ~session_grouping_auto:false ~session_verbosity:"high"
      ~session_markdown_source:true ~tps_show:false
      ~agent_color_override:"#123456" ~agent_index:3 ~auto:true
      ~context_limit:200000 (sess [ user "hi" ])
  in
  out "create.full"
    (Printf.sprintf "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%d|%s|%s|%s|%s|%d|%d"
       (esc created_full.Tui.agent) (esc created_full.Tui.model_label)
       (esc created_full.Tui.provider_label)
       (opt_s created_full.Tui.variant)
       (esc created_full.Tui.directory)
       (b01 created_full.Tui.color_enabled)
       (b01 created_full.Tui.thinking_show)
       (b01 created_full.Tui.session_grouping_auto)
       (esc created_full.Tui.session_verbosity)
       (b01 created_full.Tui.session_markdown_source)
       created_full.Tui.agent_index
       (b01 created_full.Tui.tps_show)
       (opt_s created_full.Tui.agent_color_override)
       (b01 created_full.Tui.auto)
       (match created_full.Tui.context_limit with
        | None -> "-"
        | Some n -> string_of_int n)
       (Session.count created_full.Tui.session)
       (String.length created_full.Tui.theme.Tui_theme.name));
  (* agent_color *)
  List.iter
    (fun idx ->
      let s = mk ~agent_index:idx [] in
      out (Printf.sprintf "agent_color.idx.%d" idx)
        (raised_s (fun () -> color_s (Tui.agent_color s))))
    [ 0; 1; 2; 3; 4; 5; 7; 100; -1; -6 ];
  List.iter
    (fun hex ->
      let s = mk ~agent_color_override:hex ~agent_index:2 [] in
      out (Printf.sprintf "agent_color.hex.%s" (esc hex))
        (raised_s (fun () -> color_s (Tui.agent_color s))))
    [
      "#abc"; "#abcd"; "#a1b2c3"; "#a1b2c3d4"; "transparent"; "#ABCDEF";
      "red"; "#12"; "#gggggg"; ""; "#12345"; "#1234567"; " #aabbcc";
      "#aabbcc "; "##aabbcc";
    ];
  let light_color = mk ~theme:Tui_theme.opencode_light ~agent_index:1 [] in
  outs "agent_color.light" (color_s (Tui.agent_color light_color));
  let empty_cat =
    mk
      ~theme:{ Tui_theme.default with Tui_theme.categorical = [] }
      []
  in
  out "agent_color.empty_cat"
    (raised_s (fun () -> color_s (Tui.agent_color empty_cat)));
  let no400 =
    mk
      ~theme:
        {
          Tui_theme.default with
          Tui_theme.categorical =
            [ [ (100, Tui_theme.rgb 1 2 3); (200, Tui_theme.rgb 4 5 6) ] ];
        }
      []
  in
  out "agent_color.no400"
    (raised_s (fun () -> color_s (Tui.agent_color no400)));
  (* styled direct *)
  let styled_state = mk [] in
  let styled_state_nc = mk ~color_enabled:false [] in
  let red = Tui_theme.rgb 255 0 0 in
  outs "styled.fg" (Tui.styled styled_state ~fg:red "x");
  outs "styled.fgbg"
    (Tui.styled styled_state ~fg:red ~bg:(Tui_theme.rgb 0 0 255) "x");
  outs "styled.bold" (Tui.styled styled_state ~fg:red ~bold:true "x");
  outs "styled.none" (Tui.styled styled_state "x");
  outs "styled.empty" (Tui.styled styled_state ~fg:red "");
  outs "styled.transparent"
    (Tui.styled styled_state ~fg:Tui_theme.transparent "x");
  outs "styled.nc" (Tui.styled styled_state_nc ~fg:red "x");
  outs "styled.color_true"
    (Tui.styled ~color:true styled_state_nc ~fg:red "x");
  outs "styled.color_false"
    (Tui.styled ~color:false styled_state ~fg:red "x");
  outs "styled.clamp"
    (Tui.styled styled_state
       ~fg:{ Tui_theme.r = 300; g = -5; b = 128; a = 255 }
       "x");
  (* theme helpers direct *)
  List.iteri
    (fun i alpha ->
      outs
        (Printf.sprintf "tint.%d" i)
        (color_s
           (Tui_theme.tint (Tui_theme.rgb 10 20 30)
              (Tui_theme.rgb 200 100 50) alpha)))
    [ 0.; 0.25; 0.5; 1.; -1.; 2.; nan; 0.1 ];
  List.iter
    (fun amount ->
      outs
        (Printf.sprintf "decrease.raised.%d" amount)
        (color_s
           (Tui_theme.decrease Tui_theme.default
              Tui_theme.default.Tui_theme.background_raised_base amount));
      outs
        (Printf.sprintf "decrease.nonhue.%d" amount)
        (color_s
           (Tui_theme.decrease Tui_theme.default
              (Tui_theme.rgb 1 2 3) amount));
      outs
        (Printf.sprintf "decrease.light.%d" amount)
        (color_s
           (Tui_theme.decrease Tui_theme.opencode_light
              Tui_theme.opencode_light.Tui_theme.background_raised_base
              amount)))
    [ 0; 1; 2; 9; -1; -9 ];
  (* text_width / truncate / pad / center *)
  let width_cases =
    [
      ""; "abc"; "\228\184\173\230\150\135"; "a\228\184\173b";
      "e\204\129"; "\240\159\152\128";
      "\240\159\145\168\226\128\141\240\159\145\169";
      "\027[31mred\027[0m"; "\027]8;;http://x\007link\027]8;;\007";
      "\255\254bad"; "a\tb"; "\226\150\136\226\150\128";
      "\240\159\135\186\240\159\135\184";
      "1\239\184\143\226\131\163"; "\226\128\166";
    ]
  in
  List.iteri
    (fun i s ->
      outi (Printf.sprintf "text_width.%d" i) (Tui.text_width s);
      List.iter
        (fun w ->
          outs
            (Printf.sprintf "truncate.%d.%d" i w)
            (Tui.truncate w s);
          outs (Printf.sprintf "pad.%d.%d" i w) (Tui.pad w s);
          outs (Printf.sprintf "center.%d.%d" i w) (Tui.center w s))
        [ -1; 0; 1; 2; 3; 5; 100 ])
    width_cases
let logo_section () =
  outl "logo_left" Tui.logo_left;
  outl "logo_right" Tui.logo_right;
  outl "logo_lines" Tui.logo_lines;
  outl "go_right" Tui.go_right;
  let s = mk [] in
  List.iteri
    (fun i seg ->
      outs
        (Printf.sprintf "logo_segment.%d" i)
        (Tui.logo_segment s (Tui_theme.rgb 200 100 50) true seg);
      outs
        (Printf.sprintf "logo_segment_nc.%d" i)
        (Tui.logo_segment ~color:false s (Tui_theme.rgb 200 100 50)
           false seg))
    [ "_^~,x"; "abc"; "\226\150\136_^"; ""; "a,b_c^d~e" ];
  List.iter
    (fun w ->
      List.iter
        (fun idx ->
          out
            (Printf.sprintf "logo_line.%d.%d" w idx)
            (raised_s (fun () -> esc (Tui.logo_line ~width:w s idx))))
        [ 0; 1; 2; 3; 4; -1 ])
    [ 10; 21; 22; 43; 44; 80; 120 ];
  List.iter
    (fun w ->
      List.iter
        (fun h ->
          outl
            (Printf.sprintf "logo_block.%d.%d" w h)
            (Tui.logo_block ~width:w ~height:h s);
          outl
            (Printf.sprintf "logo_block_nc.%d.%d" w h)
            (Tui.logo_block ~color:false ~width:w ~height:h s))
        [ 0; 11; 12; 24 ])
    [ 0; 10; 21; 22; 30; 43; 44; 80 ];
  outl "logo_block.light"
    (Tui.logo_block ~width:80 ~height:24
       (mk ~theme:Tui_theme.opencode_light []))

let prompt_section () =
  let cases =
    [
      ("empty", mk []);
      ("empty_idx2", mk ~placeholder_index:2 []);
      ("short", mk ~input:"hello" []);
      ("shell_empty", mk ~mode:Tui.Shell []);
      ("shell_input", mk ~mode:Tui.Shell ~input:"ls -la /tmp" []);
      ( "long_wrap",
        mk
          ~input:
            "the quick brown fox jumps over the lazy dog and then \
             keeps running far away"
          [] );
      ( "word_wrap",
        mk ~input:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa bbb" [] );
      ("newlines", mk ~input:"line one\nline two\n\nfourth" []);
      ("unicode", mk ~input:"\228\184\173\230\150\135 input \240\159\152\128" []);
      ( "meta_long",
        mk ~agent:"a very long agent name here" ~model:"some-model-id"
          ~provider:"some-provider" ~variant:"variant-x" [] );
      ("meta", mk ~model:"m" ~provider:"p" ~variant:"v" ~auto:true []);
      ("light", mk ~theme:Tui_theme.opencode_light ~input:"hi" []);
    ]
  in
  List.iter
    (fun (name, s) ->
      List.iter
        (fun w ->
          outl
            (Printf.sprintf "prompt.%s.%d" name w)
            (Tui.prompt_lines ~width:w s);
          outl
            (Printf.sprintf "prompt_nc.%s.%d" name w)
            (Tui.prompt_lines ~color:false ~width:w s))
        [ 1; 2; 3; 10; 21; 43; 44; 45; 80 ])
    cases

let git_section () =
  List.iter
    (fun dir ->
      out
        (Printf.sprintf "git_branch.%s" (esc dir))
        (opt_s (Tui.git_branch dir)))
    [
      root ^ "/repo";
      root ^ "/repo/sub/deep";
      root ^ "/repo/sub";
      root ^ "/detached";
      root ^ "/emptyhead";
      root ^ "/nonl";
      root ^ "/crlf";
      root ^ "/bare";
      root ^ "/tag";
      root ^ "/wt";
      root ^ "/wtrel";
      root ^ "/wtbad";
      root ^ "/wtempty";
      root ^ "/wtmissing";
      root ^ "/no-such-dir";
      root;
      "/";
      "";
      "rel";
      "rel/sub";
      ".";
      deep_path "deep" 40;
      deep_path "deep" 32;
      deep_path "deep" 31;
      deep_path "deep33" 33;
      deep_path "deep33" 32;
    ]

let footer_section () =
  let usage_msgs tok = [ user "q"; asst "a" tok ] in
  let cases =
    [
      ("plain", mk []);
      ("dir_home", mk ~directory:home []);
      ("dir_home_sub", mk ~directory:(home ^ "/proj/x") []);
      ("dir_outside", mk ~directory:"/etc" []);
      ("dir_sibling", mk ~directory:(home ^ "2/proj") []);
      ("dir_repo", mk ~directory:(root ^ "/repo/sub") []);
      ("dir_long", mk ~directory:(home ^ "/a/very/long/path/that/keeps/going/on/and/on") []);
      ("shell", mk ~mode:Tui.Shell ~directory:(home ^ "/proj") []);
      ("usage_none", mk (usage_msgs None));
      ("usage_zero", mk (usage_msgs (Some (tokens 0. 0. 0. 0. 0.))));
      ("usage_neg", mk (usage_msgs (Some (tokens (-5.) 0. 0. 0. 0.))));
      ("usage_frac", mk (usage_msgs (Some (tokens 100.9 0. 0. 0. 0.))));
      ("usage_999", mk (usage_msgs (Some (tokens 999. 0. 0. 0. 0.))));
      ("usage_1000", mk (usage_msgs (Some (tokens 1000. 0. 0. 0. 0.))));
      ("usage_1234", mk (usage_msgs (Some (tokens 1000. 200. 30. 4. 0.))));
      ("usage_999949", mk (usage_msgs (Some (tokens 999949. 0. 0. 0. 0.))));
      ("usage_999950", mk (usage_msgs (Some (tokens 999950. 0. 0. 0. 0.))));
      ("usage_15m", mk (usage_msgs (Some (tokens 1500000. 0. 0. 0. 0.))));
      ("usage_huge", mk (usage_msgs (Some (tokens 4.5e15 0. 0. 0. 0.))));
      ("usage_inf", mk (usage_msgs (Some (tokens infinity 0. 0. 0. 0.))));
      ("usage_nan", mk (usage_msgs (Some (tokens nan 0. 0. 0. 0.))));
      ( "usage_limit",
        mk ~context_limit:200000 (usage_msgs (Some (tokens 50000. 0. 0. 0. 0.))) );
      ( "usage_limit_half",
        mk ~context_limit:200 (usage_msgs (Some (tokens 1. 0. 0. 0. 0.))) );
      ( "usage_limit_zero",
        mk ~context_limit:0 (usage_msgs (Some (tokens 500. 0. 0. 0. 0.))) );
      ( "usage_limit_neg",
        mk ~context_limit:(-100) (usage_msgs (Some (tokens 500. 0. 0. 0. 0.))) );
      ( "usage_last_wins",
        mk
          [
            asst "old" (Some (tokens 111. 0. 0. 0. 0.));
            user "q";
            asst "new" (Some (tokens 222. 0. 0. 0. 0.));
            user "later";
          ] );
      ( "usage_skip_notokens",
        mk
          [
            asst "old" (Some (tokens 333. 0. 0. 0. 0.));
            asst "new" None;
          ] );
      ( "usage_shell",
        mk ~mode:Tui.Shell (usage_msgs (Some (tokens 500. 0. 0. 0. 0.))) );
      ( "usage_dir",
        mk ~directory:(home ^ "/proj")
          (usage_msgs (Some (tokens 12345. 0. 0. 0. 0.))) );
    ]
  in
  List.iter
    (fun (name, s) ->
      List.iter
        (fun w ->
          outs
            (Printf.sprintf "footer.%s.%d" name w)
            (Tui.footer_line ~width:w s);
          outs
            (Printf.sprintf "footer_nc.%s.%d" name w)
            (Tui.footer_line ~color:false ~width:w s))
        [ 10; 43; 44; 80; 200 ])
    cases;
  (* windows home abbreviation through footer (HOME is unix here,
     so exercise abbreviate_home directly below) *)
  List.iteri
    (fun i (home_v, input) ->
      outs
        (Printf.sprintf "abbrev.%d" i)
        (Tui_util.abbreviate_home ~home:home_v input))
    [
      ("", "/a/b");
      ("/home/x", "/home/x");
      ("/home/x", "/home/x/proj");
      ("/home/x", "/home/xy/proj");
      ("/home/x/", "/home/x/proj");
      ("/home/x", "/other");
      ("/home/x", "relative/path");
      ("/home/x", "/home/x/../y");
      ("/home/x", "/home/./x/proj");
      ("C:\\Users\\x", "C:\\Users\\x\\proj");
      ("C:\\Users\\x", "C:\\Users\\x");
      ("C:\\Users\\x", "D:\\Users\\x\\proj");
      ("C:\\Users\\x", "C:/Users/x/proj");
      ("\\\\server\\share", "\\\\server\\share\\dir");
      ("/", "/a");
      ("/home/x", "/home/x/a//b/");
    ];
  List.iteri
    (fun i (tok, pct) ->
      outs
        (Printf.sprintf "ctx_usage.%d" i)
        (Tui_util.format_context_usage tok pct))
    [
      (0, None); (1, Some 0); (999, None); (1000, None); (1049, None);
      (1050, None); (1150, None); (999949, Some 50); (999950, None);
      (1000000, None); (1234567, Some 99); (2500000, None);
      (999999999, None);
    ];
  List.iter
    (fun (w, h) ->
      let w', h' = Tui_util.clamp_terminal_size w h in
      out (Printf.sprintf "clamp.%d.%d" w h)
        (Printf.sprintf "%d,%d" w' h'))
    [ (0, 0); (1, 1); (80, 24); (2000, 1000); (2001, 1001); (-5, -9) ];
  List.iteri
    (fun i (w, text) ->
      let rows = Tui_util.wrap_rows w text in
      out
        (Printf.sprintf "wrap.%d" i)
        (String.concat ";"
           (List.map (fun (a, b) -> Printf.sprintf "%d-%d" a b) rows)))
    [
      (10, "hello world foo");
      (5, "abcdefghij");
      (5, "abcde fghij");
      (1, "ab");
      (0, "ab");
      (10, "");
      (10, "a\nb\n");
      (10, "\n");
      (4, "aa bb cc");
      (4, "aa  bb");
      (3, "\228\184\173\230\150\135\229\173\151");
      (4, "word  next");
      (6, "a b c d e f");
    ]

let message_section () =
  let msgs =
    [
      user "hello";
      asst "hi there" None;
      Message.System { text = "sys" };
      Message.Synthetic { text = "syn" };
      Message.AgentSelected;
      Message.ModelSelected;
      Message.Idle;
      Message.Compaction;
      Message.LocationSwitched;
      Message.Skill { text = "skill text" };
      Message.Shell;
      user "multi\nline\n\nend\n";
      user "";
      asst "" None;
      user "a very long message that will be truncated at small widths";
      user "\228\184\173\230\150\135\240\159\152\128";
    ]
  in
  let s = mk msgs in
  List.iter
    (fun w ->
      outl (Printf.sprintf "messages.%d" w) (Tui.message_lines ~width:w s);
      outl
        (Printf.sprintf "messages_nc.%d" w)
        (Tui.message_lines ~color:false ~width:w s))
    [ 1; 2; 3; 10; 40; 80 ]

let render_section () =
  let states =
    [
      ("home", mk ~directory:(home ^ "/proj") []);
      ("home_shell", mk ~mode:Tui.Shell []);
      ("home_input", mk ~input:"draft text" []);
      ("home_meta", mk ~model:"m" ~provider:"p" ~variant:"v" []);
      ( "chat",
        mk ~directory:(root ^ "/repo")
          [ user "hello"; asst "hi" (Some (tokens 1234. 0. 0. 0. 0.)) ] );
      ( "chat_many",
        mk
          (List.init 30 (fun i ->
               if i mod 2 = 0 then user ("msg " ^ string_of_int i)
               else asst ("reply " ^ string_of_int i) None)) );
      ("light", mk ~theme:Tui_theme.opencode_light []);
    ]
  in
  List.iter
    (fun (name, s) ->
      List.iter
        (fun (w, h) ->
          outl
            (Printf.sprintf "render.%s.%d.%d" name w h)
            (Tui.render_lines ~width:w ~height:h s))
        [
          (80, 24); (44, 12); (43, 12); (22, 12); (21, 12); (10, 5);
          (1, 1); (200, 40); (80, 11); (80, 2); (0, 0);
        ];
      outl
        (Printf.sprintf "render_nc.%s" name)
        (Tui.render_lines ~color:false ~width:80 ~height:24 s);
      outs
        (Printf.sprintf "render_str.%s" name)
        (Tui.render ~width:60 ~height:20 s))
    states

let step_section () =
  let keys =
    [
      Tui.Char "h"; Tui.Char "i"; Tui.Backspace; Tui.Char "!";
      Tui.Char "x"; Tui.Enter; Tui.Char "!"; Tui.Char "l";
      Tui.Char "s"; Tui.Escape; Tui.Char "a"; Tui.Enter;
      Tui.Enter; Tui.Char " "; Tui.Enter; Tui.Ctrl_l; Tui.Other;
      Tui.Escape; Tui.Char "\240\159\152\128"; Tui.Backspace;
      Tui.Char "e\204\129"; Tui.Backspace; Tui.Backspace;
      Tui.Ctrl_c;
    ]
  in
  let state = ref (mk ~placeholder_index:5 []) in
  List.iteri
    (fun i key ->
      let next, action = Tui.step !state key in
      state := next;
      out
        (Printf.sprintf "step.%d" i)
        (Printf.sprintf "%s|%s" (state_s next)
           (match action with
            | Tui.Continue -> "continue"
            | Tui.Exit -> "exit"
            | Tui.Submit text -> "submit:" ^ esc text)))
    keys;
  (* submit trims and shell submit *)
  let s1 = mk ~mode:Tui.Shell ~input:"  ls -la  " ~placeholder_index:2 [] in
  let n1, a1 = Tui.step s1 Tui.Enter in
  out "step.shell_submit"
    (Printf.sprintf "%s|%s" (state_s n1)
       (match a1 with
        | Tui.Submit t -> "submit:" ^ esc t
        | _ -> "other"));
  let s2 = mk ~input:"!" [] in
  let n2, a2 = Tui.step s2 (Tui.Char "!") in
  out "step.bang_nonempty"
    (Printf.sprintf "%s|%s" (state_s n2)
       (match a2 with Tui.Continue -> "continue" | _ -> "other"));
  List.iteri
    (fun i s -> outs (Printf.sprintf "drop_last.%d" i) (Tui.drop_last_char s))
    [
      ""; "a"; "ab"; "\240\159\152\128"; "a\240\159\152\128";
      "e\204\129"; "\228\184\173\230\150\135";
      "\240\159\145\168\226\128\141\240\159\145\169";
    ]

let read_key_section () =
  let cases =
    [
      "abc";
      "\003\004\012\r\n\127\008\027";
      "\195\169\228\184\173\240\159\152\128";
      "\195";
      "\228\184";
      "\255\254";
      "";
      "a\027[B";
      "\240\159\152";
    ]
  in
  List.iteri
    (fun i bytes ->
      let r, w = Unix.pipe () in
      ignore (Unix.write w (Bytes.of_string bytes) 0 (String.length bytes));
      Unix.close w;
      let names = ref [] in
      for _ = 1 to String.length bytes + 1 do
        let key = Tui.read_key r in
        names :=
          (match key with
           | Tui.Char s -> "char:" ^ esc s
           | Tui.Enter -> "enter"
           | Tui.Backspace -> "backspace"
           | Tui.Ctrl_c -> "ctrl_c"
           | Tui.Ctrl_d -> "ctrl_d"
           | Tui.Ctrl_l -> "ctrl_l"
           | Tui.Escape -> "escape"
           | Tui.Other -> "other")
          :: !names
      done;
      Unix.close r;
      out (Printf.sprintf "read_key.%d" i)
        (String.concat ";" (List.rev !names)))
    cases

let terminal_section () =
  let w, h = Tui.terminal_size () in
  out "terminal_size" (Printf.sprintf "%d,%d" w h)

let nohome_section () =
  setup_fs ();
  terminal_section ();
  let s = mk ~directory:(home ^ "/proj") [] in
  outs "footer.nohome" (Tui.footer_line ~width:80 s);
  outs "footer_nc.nohome" (Tui.footer_line ~color:false ~width:80 s);
  outl "render.nohome"
    (Tui.render_lines ~color:false ~width:60 ~height:20
       (mk ~directory:(root ^ "/repo") [ user "hi" ]))

let runlines_section () =
  let session = sess [ user "seed" ] in
  let code = Tui.run session in
  outi "runlines.code" code;
  outi "runlines.count" (Session.count session);
  List.iteri
    (fun i m ->
      out
        (Printf.sprintf "runlines.msg.%d" i)
        (Message.type_name m ^ ":" ^ esc (Message.text_of m)))
    (Session.history session)

let runtty_section () =
  setup_fs ();
  let session = sess [ user "seed" ] in
  let code =
    Tui.run ~agent:"build" ~model:"m" ~provider:"p"
      ~directory:(home ^ "/proj") session
  in
  Printf.printf "\nRUNTTY|%d|%d|" code (Session.count session);
  List.iter
    (fun m ->
      Printf.printf "%s:%s;" (Message.type_name m) (esc (Message.text_of m)))
    (Session.history session);
  Printf.printf "\n";
  flush stdout

let () =
  match Sys.argv with
  | [| _; "terminal" |] -> terminal_section ()
  | [| _; "nohome" |] -> nohome_section ()
  | [| _; "runlines" |] -> runlines_section ()
  | [| _; "runtty" |] -> runtty_section ()
  | _ ->
      main_section ();
      logo_section ();
      prompt_section ();
      git_section ();
      footer_section ();
      message_section ();
      render_section ();
      step_section ();
      read_key_section ()

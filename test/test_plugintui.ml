(* plugintui: codex/muse/mini are real plugin-owned frontend
   renderers (separate processes, frame protocol), each with its
   own layout/cells/composer/footer/keymap state -- not host
   descriptor recoloring. Split pane: resize/scroll/F6 focus. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let repo =
  let rec go dir depth =
    if
      Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
      && Sys.file_exists (Filename.concat dir "dune-project")
    then dir
    else if depth = 0 then failwith "repo root not found"
    else go (Filename.dirname dir) (depth - 1)
  in
  go (Sys.getcwd ()) 8


let shared_sources =
  [
    "ocmini_cmd.ml";
    "ocmini_tools.ml";
    "ocmini_error.ml";
    "muse_common.ml";
    "waterfall_actions.ml";
  ]

let shared_path file =
  let ocmini = Filename.concat repo ("plugins/ocmini/" ^ file) in
  if Sys.file_exists ocmini then ocmini
  else Filename.concat repo ("plugins/muse-mode/" ^ file)

let shared_cp =
  String.concat " "
    (List.map (fun file -> Filename.quote (shared_path file)) shared_sources)

let shared_ml = String.concat " " shared_sources

let compile_frontend plugin common =
  let root = Filename.temp_file "plugintui" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let src = Filename.concat repo ("plugins/" ^ plugin) in
  let common_file =
    match common with
    | Some file when not (List.mem file shared_sources) ->
        Filename.quote (Filename.concat src file)
    | _ -> ""
  in
  let command =
    Printf.sprintf
      "cp %s %s %s %s %s %s && cd %s && ocamlopt -thread -o frontend unix.cmxa threads.cmxa json.ml plugin_sdk.ml %s %s frontend.ml"
      (Filename.quote (Filename.concat repo "lib/json.ml"))
      (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
      shared_cp
      common_file
      (Filename.quote (Filename.concat src "frontend.ml"))
      (Filename.quote root) (Filename.quote root) shared_ml
      (match common with
       | Some file when not (List.mem file shared_sources) -> file
       | _ -> "")
  in
  check ("compile " ^ plugin) (Sys.command command = 0);
  Filename.concat root "frontend"

let state_fields =
  [
    ("input", Json.String "");
    ("cursor", Json.Number "0");
    ("model", Json.String "iceman-free");
    ("provider", Json.String "opencode");
    ("agent", Json.String "build");
    ("variant", Json.String "");
    ("directory", Json.String "/tmp/proj");
    ("version", Json.String "2.5.1");
    ("tokens", Json.String "1.2k tokens");
    ("running", Json.Bool true);
    ("notice", Json.String "");
    ("pending", Json.Number "0");
    ("shell", Json.Bool false);
    ("exitArmed", Json.Bool false);
    ("now", Json.Number "1000.0");
    ("sessionID", Json.String "ses_test");
    ("messages", Json.Number "2");
  ]

let frame_with path ~settled ~fields =
  match Frontend_plugin.spawn path with
  | None -> failwith ("spawn " ^ path)
  | Some renderer ->
      let frame =
        Frontend_plugin.frame renderer ~width:100 ~height:30 ~settled
          ~live:[] ~state_fields:fields
      in
      let name = renderer.Frontend_plugin.name in
      let keys = renderer.Frontend_plugin.keys in
      let blockers = renderer.Frontend_plugin.blockers in
      (match frame with
       | None -> failwith ("frame " ^ name)
       | Some frame ->
           let text =
             String.concat "\n"
               (frame.Frontend_plugin.settled
               @ frame.Frontend_plugin.live
               @ frame.Frontend_plugin.footer)
           in
           Frontend_plugin.close renderer;
           (name, keys, text, frame, blockers))

let default_settled =
  [
    ("user", "hello there", "");
    ("reasoning", "thinking hard", "");
    ("assistant", "done that", "");
    ("error", "it broke\nsecond line", "");
  ]

let frame_of path =
  frame_with path ~settled:default_settled ~fields:state_fields

(* rich snapshot: question form + goal + agent roster *)
let rich_fields =
  state_fields
  @ [
      ( "question",
        Json.Object
          [
            ("title", Json.String "选哪个方案");
            ( "fields",
              Json.Array
                [
                  Json.Object
                    [
                      ("key", Json.String "plan");
                      ("label", Json.String "方案");
                      ("description", Json.String "二选一");
                      ("type", Json.String "string");
                      ("required", Json.Bool true);
                      ("custom", Json.Bool true);
                      ( "options",
                        Json.Array
                          [
                            Json.Object
                              [
                                ("label", Json.String "快速");
                                ("description", Json.String "先上线");
                                ("checked", Json.Bool false);
                              ];
                            Json.Object
                              [
                                ("label", Json.String "稳妥");
                                ("description", Json.String "");
                                ("checked", Json.Bool false);
                              ];
                          ] );
                      ("answer", Json.String "");
                    ];
                ] );
            ("tab", Json.Number "0");
            ("selected", Json.Number "1");
            ("editing", Json.Bool false);
            ("text", Json.String "");
            ("error", Json.String "");
            ("review", Json.Bool false);
            ("single", Json.Bool true);
          ] );
      ( "goal",
        Json.Object
          [
            ("objective", Json.String "把测试跑绿");
            ("status", Json.String "active");
            ("reason", Json.String "");
            ("rounds", Json.Number "2");
            ("maxRounds", Json.Number "10");
          ] );
      ( "agents",
        Json.Array
          [
            Json.Object
              [
                ("id", Json.String "build");
                ("name", Json.String "build");
                ("description", Json.String "");
                ("mode", Json.String "primary");
                ("current", Json.Bool true);
              ];
            Json.Object
              [
                ("id", Json.String "plan");
                ("name", Json.String "plan");
                ("description", Json.String "");
                ("mode", Json.String "primary");
                ("current", Json.Bool false);
              ];
          ] );
      ("approval", Json.Null);
      ("blocker", Json.String "form");
    ]

let approval_fields =
  List.filter (fun (name, _) -> name <> "notice") state_fields
  @ [
      ("notice", Json.String "503 overloaded");
      ("question", Json.Null);
      ("goal", Json.Null);
      ("agents", Json.Array []);
      ( "approval",
        Json.Object
          [
            ("action", Json.String "shell");
            ( "resources",
              Json.Array [ Json.String "rm -rf build" ] );
            ("message", Json.String "");
            ("stage", Json.String "permission");
            ( "options",
              Json.Array
                [
                  Json.String "Allow once";
                  Json.String "Always allow";
                  Json.String "Reject";
                ] );
            ("selected", Json.Number "2");
            ("alwaysLines", Json.Array []);
            ("rejectMessage", Json.String "");
          ] );
      ("blocker", Json.String "permission");
    ]

let () =
  let codex_name, codex_keys, codex, _, codex_blockers =
    frame_of (compile_frontend "codex-skin" (Some "codex_skin_common.ml"))
  in
  check "codex host blocker footer" (not codex_blockers);
  check "codex name" (codex_name = "codex");
  check "codex keys" (List.mem "ctrl+t" codex_keys);
  check "codex header" (contains codex "OpenAI Codex" && contains codex "(v2.5.1)");
  check "codex getting started" (contains codex "/permissions");
  check "codex user cell" (contains codex "hello there");
  check "codex error cell" (contains codex "■");
  check "codex composer" (contains codex "Ask Codex to do anything");
  check "codex working" (contains codex "Working");
  check "codex footer" (contains codex "esc" && contains codex "iceman-free");
  check "codex no muse banner" (not (contains codex "个人助理"));
  let muse_path = compile_frontend "muse-mode" (Some "muse_common.ml") in
  let muse_name, muse_keys, muse, _, muse_blockers = frame_of muse_path in
  check "muse blockers" muse_blockers;
  check "muse name" (muse_name = "muse");
  check "muse keys" (List.mem "ctrl+p" muse_keys);
  check "muse banner" (contains muse "Muse · 个人助理");
  check "muse labels" (contains muse "你" && contains muse "Muse");
  check "muse boxed composer" (contains muse "╭" && contains muse "╰");
  check "muse working" (contains muse "Muse 工作中");
  check "muse footer" (contains muse "ctrl+p 记忆");
  let mini_path = compile_frontend "ocmini" None in
  let mini_name, mini_keys, mini, _, mini_blockers = frame_of mini_path in
  check "mini blockers" mini_blockers;
  check "mini name" (mini_name = "mini");
  check "mini keys" (List.mem "ctrl+t" mini_keys);
  check "mini header" (contains mini "mini · 单一全局对话");
  check "mini placeholder" (contains mini "切换到 ember");
  check "mini working yoyo" (contains mini "Working");
  check "mini info last" (contains mini "opencode/iceman-free");
  check "mini no box" (not (contains mini "╭"));
  (* question/goal/agent rendering + plain-language errors *)
  let error_settled = [ ("error", "429", "") ] in
  let _, _, muse_rich, muse_frame, _ =
    frame_with muse_path ~settled:error_settled ~fields:rich_fields
  in
  check "muse question title" (contains muse_rich "需要你确认" || contains muse_rich "选哪个方案");
  check "muse question field" (contains muse_rich "方案" && contains muse_rich "必填");
  check "muse question selected" (contains muse_rich "› 2. 稳妥");
  check "muse question custom" (contains muse_rich "自定义回答");
  check "muse question hint" (contains muse_rich "esc 取消");
  check "muse goal" (contains muse_rich "把测试跑绿" && contains muse_rich "轮次 2/10");
  check "muse agents" (contains muse_rich "●build" && contains muse_rich "○plan");
  check "muse error plain"
    (contains muse_rich "限流" && contains muse_rich "怎么办"
     && contains muse_rich "原始错误：429");
  check "muse question cursor in footer"
    (muse_frame.Frontend_plugin.cursor_row
     < List.length muse_frame.Frontend_plugin.footer);
  let _, _, mini_rich, _, _ =
    frame_with mini_path ~settled:error_settled ~fields:rich_fields
  in
  check "mini question" (contains mini_rich "选哪个方案" && contains mini_rich "› 2. 稳妥");
  check "mini question custom" (contains mini_rich "Type your own answer");
  check "mini goal" (contains mini_rich "Goal" && contains mini_rich "把测试跑绿");
  check "mini agents" (contains mini_rich "●build" && contains mini_rich "○plan");
  check "mini error plain"
    (contains mini_rich "限流" && contains mini_rich "原始错误：429");
  (* approval blocker + error notice, plain language *)
  let _, _, muse_appr, _, _ =
    frame_with muse_path ~settled:[] ~fields:approval_fields
  in
  check "muse approval" (contains muse_appr "需要授权" && contains muse_appr "rm -rf build");
  check "muse approval options"
    (contains muse_appr "允许一次" && contains muse_appr "› 3. 拒绝");
  check "muse notice plain"
    (contains muse_appr "服务端自己出故障" && contains muse_appr "原始错误：503");
  let _, _, mini_appr, _, _ =
    frame_with mini_path ~settled:[] ~fields:approval_fields
  in
  check "mini approval"
    (contains mini_appr "Permission required: shell"
     && contains mini_appr "› 3. Reject");
  check "mini notice plain" (contains mini_appr "服务端自己出故障");
  (* split: resize/scroll/F6 *)
  (* split: resize/scroll/F6, frame composed by the plugin
     layout renderer *)
  let split_frontend =
    let root = Filename.temp_file "plugintui-split" "" in
    Sys.remove root;
    Unix.mkdir root 0o755;
    let src = Filename.concat repo "plugins/cxu" in
    let command =
      Printf.sprintf
        "cp %s %s %s %s %s && cd %s && ocamlopt -thread -o frontend \
         unix.cmxa threads.cmxa json.ml plugin_sdk.ml split_common.ml \
         frontend.ml"
        (Filename.quote (Filename.concat repo "lib/json.ml"))
        (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
        (Filename.quote (Filename.concat src "split_common.ml"))
        (Filename.quote (Filename.concat src "frontend.ml"))
        (Filename.quote root) (Filename.quote root)
    in
    check "compile split frontend" (Sys.command command = 0);
    Filename.concat root "frontend"
  in
  let session = Session.create_new ~title:"First" () in
  for i = 1 to 20 do
    ignore
      (Session.add_message session
         (Message.user (Printf.sprintf "line %d" i)))
  done;
  let tui =
    Tui.create ~model:"test-model" ~provider:"test"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let state = Tui_app.create ~width:120 ~height:30 tui in
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object
         [
           ("split", Json.String "right");
           ("frontendRenderer", Json.String split_frontend);
         ])
  in
  let ratio state =
    match state.Tui_app.split with
    | Some pane -> pane.Tui_app.ratio
    | None -> failwith "split missing"
  in
  check "split ratio 50" (ratio state = 50);
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "resize-grow") ])
  in
  check "split resize grow" (ratio state = 55);
  let state, _ =
    Tui_app.step_term_event state (`Key (`Arrow `Left, [ `Meta ]))
  in
  check "split alt-left shrink" (ratio state = 50);
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "scroll-up") ])
  in
  (match state.Tui_app.split with
   | Some pane -> check "split scroll" (pane.Tui_app.scroll = 5)
   | None -> failwith "split missing");
  let frame =
    String.concat "\n"
      (Tui_app.render_lines ~color:false ~width:120 ~height:30 state)
  in
  check "split scroll hint" (contains frame "alt+pgdn");
  let _state, action =
    Tui_app.step_term_event state (`Key (`Function 6, []))
  in
  check "split F6 focus"
    (match action with Tui_app.Activate_session _ -> true | _ -> false);

  (* generic host hooks for plugin frontends (codex9) *)
  check "wheel decode"
    (Mini.decode_keys "\027[<64;10;5M" = [ Mini.Wheel_up ]
     && Mini.decode_keys "\027[<65;10;5M" = [ Mini.Wheel_down ]);
  check "ctrl+space decode"
    (Mini.decode_keys "\000" = [ Mini.Ctrl_space ]);
  check "f3 decode"
    (Mini.decode_keys "\027OR" = [ Mini.Function_key 3 ]
     && Mini.decode_keys "\027[13~" = [ Mini.Function_key 3 ]);
  check "osc reply swallowed"
    (Mini.decode_keys "\027]11;rgb:1010/1010/1010\007x"
     = [ Mini.Other; Mini.Char "x" ]);
  check "osc palette parse"
    (Mini.parse_osc_color_reply
       "\027]10;rgb:ffff/8080/0000\007\027]11;rgb:10/20/30\027\\"
     = (Some (255, 128, 0), Some (16, 32, 48)));
  check "osc palette absent"
    (Mini.parse_osc_color_reply "nothing" = (None, None));
  let tokens input output =
    {
      Message.input;
      output;
      reasoning = 0.;
      cache_read = 100.;
      cache_write = 0.;
    }
  in
  check "last context used is last step not cumulative"
    (Mini.last_context_used
       [
         Message.assistant ~agent:"build" ~model:(Message.parse_model_ref "opencode/m")
           ~tokens:(tokens 50000. 1000.) [];
         Message.user "again";
         Message.assistant ~agent:"build" ~model:(Message.parse_model_ref "opencode/m")
           ~tokens:(tokens 62000. 0.) [];
       ]
     = 62100);
  check "tool detail carries status and exit metadata"
    (contains
       (Mini.tool_detail
          (Message.Completed
             {
               input = [ ("command", Message.String "make") ];
               content = [];
               metadata = Some [ ("exit", Message.Int 2) ];
             }))
       "\"exit\":2");
  (* permission decisions persist in state for frontends *)
  let session2 = Session.create_new ~title:"Perm" () in
  let live = Mini_live.create session2 in
  let request : Permission.request =
    {
      id = "per_test";
      session_id = session2.Session.id;
      action = "shell";
      resources = [ "make test" ];
      save = Some [ "make *" ];
      source = None;
      message = None;
      required = false;
      metadata = [];
      metadata_json = None;
      tool_name = None;
      tool_input = None;
      scope = None;
      files = None;
    }
  in
  let live = Mini_live.request_permission live request in
  let live, action = Mini_live.step_key live Mini.Enter in
  check "permission reply action"
    (match action with Mini_live.Permission_reply _ -> true | _ -> false);
  check "permission decision recorded"
    (match live.Mini_live.permission_decisions with
     | [ d ] ->
         d.Mini_live.decision = "once" && d.action = "shell"
         && d.resources = [ "make test" ]
     | _ -> false);
  print_endline "test_plugintui ok"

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

let compile_frontend plugin common =
  let root = Filename.temp_file "plugintui" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let src = Filename.concat repo ("plugins/" ^ plugin) in
  let common_file =
    match common with
    | Some file -> Filename.quote (Filename.concat src file)
    | None -> ""
  in
  let command =
    Printf.sprintf
      "cp %s %s %s %s %s && cd %s && ocamlopt -thread -o frontend unix.cmxa threads.cmxa json.ml plugin_sdk.ml %s frontend.ml"
      (Filename.quote (Filename.concat repo "lib/json.ml"))
      (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
      common_file
      (Filename.quote (Filename.concat src "frontend.ml"))
      (Filename.quote root) (Filename.quote root)
      (match common with Some file -> file | None -> "")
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

let frame_of path =
  match Frontend_plugin.spawn path with
  | None -> failwith ("spawn " ^ path)
  | Some renderer ->
      let frame =
        Frontend_plugin.frame renderer ~width:100 ~height:30
          ~settled:
            [
              ("user", "hello there", "");
              ("reasoning", "thinking hard", "");
              ("assistant", "done that", "");
              ("error", "it broke\nsecond line", "");
            ]
          ~live:[] ~state_fields
      in
      let name = renderer.Frontend_plugin.name in
      let keys = renderer.Frontend_plugin.keys in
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
           (name, keys, text, frame))

let () =
  let codex_name, codex_keys, codex, _ =
    frame_of (compile_frontend "codex-skin" (Some "codex_skin_common.ml"))
  in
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
  let muse_name, muse_keys, muse, _ =
    frame_of (compile_frontend "muse-mode" (Some "muse_common.ml"))
  in
  check "muse name" (muse_name = "muse");
  check "muse keys" (List.mem "ctrl+p" muse_keys);
  check "muse banner" (contains muse "Muse · 个人助理");
  check "muse labels" (contains muse "你" && contains muse "Muse");
  check "muse boxed composer" (contains muse "╭" && contains muse "╰");
  check "muse working" (contains muse "Muse 工作中");
  check "muse footer" (contains muse "ctrl+p 记忆");
  let mini_name, mini_keys, mini, _ =
    frame_of (compile_frontend "ocmini" None)
  in
  check "mini name" (mini_name = "mini");
  check "mini keys" (List.mem "ctrl+t" mini_keys);
  check "mini header" (contains mini "mini · 单一全局对话");
  check "mini placeholder" (contains mini "切换到 ember");
  check "mini working yoyo" (contains mini "Working");
  check "mini info last" (contains mini "opencode/iceman-free");
  check "mini no box" (not (contains mini "╭"));
  (* split: resize/scroll/F6 *)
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
      (Json.Object [ ("split", Json.String "right") ])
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
  print_endline "test_plugintui ok"

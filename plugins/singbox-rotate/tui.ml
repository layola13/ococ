(* breaklimit tui part: /breaklimit-start, /breaklimit-stop,
   /breaklimit-next, /breaklimit-status, /breaklimit-probe slash
   commands plus the missing-sing-box confirm dialog.

   Dialogs go through the host TUI (ui.dialog protocol): the
   plugin emits {"type":"dialog","seq":N,"kind":"confirm",...}
   on stdout and the host answers {"type":"dialog_result",
   "seq":N,"value":true|false}. Nothing is ever written to
   /dev/tty, so the full-screen TUI layout is never corrupted.
   Only /breaklimit-start asks (the TUI is running then); startup
   detection in the server part cannot block, it only logs. *)

open Plugin_sdk

let dialog_seq = ref 0

let dialog_confirm ~title ~message ~confirm_label ~cancel_label =
  incr dialog_seq;
  let seq = !dialog_seq in
  emit
    (Json.Object
       [
         ("type", Json.String "dialog");
         ("seq", Json.Number (string_of_int seq));
         ("kind", Json.String "confirm");
         ("title", Json.String title);
         ("message", Json.String message);
         ("confirmLabel", Json.String confirm_label);
         ("cancelLabel", Json.String cancel_label);
       ]);
  let rec await () =
    match input_line stdin with
    | exception End_of_file -> false
    | line -> (
        match Json.parse line with
        | Ok json
          when Json.find "type" json = Some (Json.String "dialog_result")
               && Json.find "seq" json
                  = Some (Json.Number (string_of_int seq)) -> (
            match Json.find "value" json with
            | Some (Json.Bool true) -> true
            | _ -> false)
        | Ok _ -> await ()
        | Error _ -> await ())
  in
  await ()

let record f =
  let state = Breaklimit_common.read_state () in
  Breaklimit_common.write_state (f state)

let start_run _ =
  record (fun s -> { s with enabled = true; exhausted = [] });
  match Breaklimit_common.find_sing_box () with
  | Some _ -> Ok [ "breaklimit: 已开启（sing-box 就绪）" ]
  | None ->
      if
        dialog_confirm ~title:"sing-box 未安装"
          ~message:
            "breaklimit 需要 sing-box 才能切换节点。现在下载安装到 \
             ~/.local/state/opencode/singbox-rotate/bin ？"
          ~confirm_label:"安装" ~cancel_label:"取消"
      then
        match Breaklimit_common.install_sing_box () with
        | Some bin ->
            Ok
              [
                "breaklimit: 已开启，sing-box 安装于 " ^ bin
                ^ "（本轮生效）";
              ]
        | None -> Ok [ "breaklimit: 已开启，但 sing-box 安装失败" ]
      else Ok [ "breaklimit: 已开启；未安装 sing-box，本轮不切换" ]

let cmd_start =
  {
    (default_tui_command ~key:"breaklimit.start") with
    id = Some "breaklimit.start";
    title = Some "Breaklimit start";
    description = Some "Enable free-limit node rotation";
    slash_name = Some "breaklimit-start";
    run = start_run;
  }

let cmd_stop =
  {
    (default_tui_command ~key:"breaklimit.stop") with
    id = Some "breaklimit.stop";
    title = Some "Breaklimit stop";
    description = Some "Disable free-limit node rotation";
    slash_name = Some "breaklimit-stop";
    run =
      (fun _ ->
        record (fun s -> { s with enabled = false });
        Ok [ "breaklimit: 已关闭" ]);
  }

let cmd_next =
  {
    (default_tui_command ~key:"breaklimit.next") with
    id = Some "breaklimit.next";
    title = Some "Breaklimit next";
    description = Some "Switch to the next node in speed order";
    slash_name = Some "breaklimit-next";
    run =
      (fun _ ->
        let open Breaklimit_common in
        let state = read_state () in
        (match state.nodes with
         | [] -> ()
         | nodes ->
             let n = List.length nodes in
             let idx =
               let rec find i = function
                 | [] -> 0
                 | (node : node) :: _ when node.tag = state.current -> i
                 | _ :: rest -> find (i + 1) rest
               in
               find 0 nodes
             in
             let next = List.nth nodes ((idx + 1) mod n) in
             (* Really move the selector, not just the display. *)
             if next.tag <> "" then
               ignore (clash_put_pool ~api_port:state.api_port next.tag);
             write_state
               {
                 state with
                 current = next.tag;
                 current_ms = next.ms;
                 exhausted =
                   (if state.current = "" then state.exhausted
                    else state.current :: state.exhausted);
               });
        Ok [ status_text (read_state ()) ]);
  }

let cmd_status =
  {
    (default_tui_command ~key:"breaklimit.status") with
    id = Some "breaklimit.status";
    title = Some "Breaklimit status";
    description = Some "Show rotation state";
    slash_name = Some "breaklimit-status";
    run =
      (fun _ ->
        Ok [ Breaklimit_common.status_text (Breaklimit_common.read_state ()) ]);
  }

let cmd_probe =
  {
    (default_tui_command ~key:"breaklimit.probe") with
    id = Some "breaklimit.probe";
    title = Some "Breaklimit probe";
    description = Some "Clear node table so the next turn re-probes";
    slash_name = Some "breaklimit-probe";
    run =
      (fun _ ->
        record (fun s -> { s with nodes = []; current = ""; current_ms = 0 });
        Ok [ "breaklimit: 已重置节点表，下一轮重新测速" ]);
  }

let () =
  serve_tui
    {
      id = "singbox-rotate.tui";
      commands = [ cmd_start; cmd_stop; cmd_next; cmd_status; cmd_probe ];
      toasts = [];
      slots = [ "append:sidebar.content" ];
      slot_texts =
        [
          ( "append",
            "sidebar.content",
            "breaklimit: /breaklimit-start · /breaklimit-next · /breaklimit-status · /breaklimit-stop" );
        ];
      on_cleanup = (fun () -> ());
    }

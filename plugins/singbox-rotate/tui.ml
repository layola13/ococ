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

let dialog_confirm ~title ~message ~confirm_label ~cancel_label ?size () =
  incr dialog_seq;
  (match size with
   | Some size ->
       emit
         (Json.Object
            [ ("type", Json.String "dialog_set");
              ("size", Json.String size) ])
   | None -> ());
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

let record f = ignore (Breaklimit_common.update_state f)

(* 1-based position of [tag] in the speed-ordered table (br-N). *)
let br_index nodes tag =
  let rec go i = function
    | [] -> 0
    | (n : Breaklimit_common.node) :: _ when n.tag = tag -> i + 1
    | _ :: rest -> go (i + 1) rest
  in
  go 0 nodes

(* Delay-probe [tries] times, best latency wins. Mirrors the
   server-side probe so startup and manual re-probe agree. *)
let probe_latency ~api_port ~tries ~timeout_ms tag =
  let rec loop left best =
    if left <= 0 then best
    else
      let next =
        Breaklimit_common.clash_delay_once ~api_port ~timeout_ms tag
      in
      let best =
        match (best, next) with
        | None, x -> x
        | x, None -> x
        | Some a, Some b -> Some (min a b)
      in
      if best <> None then best else loop (left - 1) best
  in
  loop tries None

(* Re-probe every node from the tui process (Clash API on the recorded
   api_port), mark dead ones alive = false (never dropped), re-measure
   the fastest few, sort usable-by-latency first and persist. This is
   the "测速" button behind the status window and the tail of every
   restart.

   Parameters (tries/timeout/speedtest URL+top) come from the shared
   state published by the server part, so both parts measure the
   same way. Throughput sampling moves the pool selector, so the
   previously selected node is restored afterwards. *)
let reprobe () =
  let open Breaklimit_common in
  let state = read_state () in
  if state.nodes = [] then state
  else begin
    let timeout_ms = state.speed_timeout_s * 1000 in
    let probed =
      pmap ~workers:8
        (fun (n : node) ->
          match
            probe_latency ~api_port:state.api_port
              ~tries:state.speed_tries ~timeout_ms n.tag
          with
          | Some ms -> Some { n with ms; alive = true }
          | None -> Some { n with alive = false })
        state.nodes
    in
    (* Eligible-and-alive first (by latency), then the rest; dead
       nodes trail by tag. Region-excluded nodes stay listed. *)
    let sorted =
      List.stable_sort
        (fun (a : node) b ->
          match
            (a.eligible && a.alive, b.eligible && b.alive, a.alive, b.alive)
          with
          | true, true, _, _ -> compare a.ms b.ms
          | true, false, _, _ -> -1
          | false, true, _, _ -> 1
          | false, false, true, false -> -1
          | false, false, false, true -> 1
          | false, false, _, _ -> compare a.tag b.tag)
        probed
    in
    let measured =
      List.mapi
        (fun i (n : node) ->
          if i < state.speedtest_top && n.eligible && n.alive then
            {
              n with
              speed =
                measure_speed ~port:state.port ~url:state.speedtest_url
                  ~timeout_s:(float_of_int state.speedtest_timeout_s)
                  n.tag state.api_port;
            }
          else n)
        sorted
    in
    (* measure_speed switches the selector per sample: put the
       user's node back so the displayed current node is really
       the active egress. *)
    let current =
      if
        List.exists
          (fun (n : node) -> n.tag = state.current && n.eligible && n.alive)
          measured
      then state.current
      else
        (match
           List.find_opt
             (fun (n : node) -> n.eligible && n.alive)
             measured
         with
         | Some n -> n.tag
         | None -> state.current)
    in
    if current <> "" then
      ignore (clash_put_pool ~api_port:state.api_port current);
    let current_ms =
      match List.find_opt (fun (n : node) -> n.tag = current) measured with
      | Some n -> n.ms
      | None -> 0
    in
    let index = br_index measured current in
    let updated =
      { state with nodes = measured; current; current_ms; index }
    in
    write_state updated;
    updated
  end

(* Read the saved sing-box config's ports so a restart reuses them. *)
let saved_ports () =
  let path = Filename.concat (Breaklimit_common.state_dir ()) "sing-box.json" in
  match Breaklimit_common.read_file path with
  | None -> (None, None)
  | Some text -> (
      match Json.parse text with
      | Error _ -> (None, None)
      | Ok json ->
          let port =
            match Json.find "inbounds" json with
            | Some (Json.Array (first :: _)) -> (
                match Json.find "listen_port" first with
                | Some v -> Json.as_int v
                | None -> None)
            | _ -> None
          in
          let api_port =
            match Json.find "experimental" json with
            | Some exp -> (
                match Json.find "clash_api" exp with
                | Some api -> (
                    match Json.find "external_controller" api with
                    | Some (Json.String addr) -> (
                        match String.rindex_opt addr ':' with
                        | Some i ->
                            int_of_string_opt
                              (String.sub addr (i + 1)
                                 (String.length addr - i - 1))
                        | None -> None)
                    | _ -> None)
                | None -> None)
            | None -> None
          in
          (port, api_port))

(* Node identity table from the saved sing-box config, so a restart
   after /breaklimit-kill (which clears the state table) can still
   re-probe: tags are node-<n> and identical to the ones the server
   assigns, and each outbound carries its address/type/port. *)
let nodes_from_config () =
  let path = Filename.concat (Breaklimit_common.state_dir ()) "sing-box.json" in
  match Breaklimit_common.read_file path with
  | None -> []
  | Some text -> (
      match Json.parse text with
      | Error _ -> []
      | Ok json -> (
          match Json.find "outbounds" json with
          | Some (Json.Array outbounds) ->
              List.filter_map
                (function
                  | Json.Object fields ->
                      let get name =
                        match List.assoc_opt name fields with
                        | Some (Json.String s) -> s
                        | _ -> ""
                      in
                      let tag = get "tag" in
                      let kind = get "type" in
                      if
                        tag = "" || kind = ""
                        || List.mem kind
                             [ "selector"; "urltest"; "direct"; "block"; "dns" ]
                      then None
                      else
                        let port =
                          match List.assoc_opt "server_port" fields with
                          | Some (Json.Number n) ->
                              Option.value (int_of_string_opt n) ~default:0
                          | _ -> 0
                        in
                        let transport =
                          match List.assoc_opt "transport" fields with
                          | Some t -> (
                              match Json.find "type" t with
                              | Some (Json.String s) -> s
                              | _ -> "tcp")
                          | None -> "tcp"
                        in
                        Some
                          {
                            Breaklimit_common.tag;
                            name = (get "server" ^ ":" ^ string_of_int port);
                            host = get "server";
                            kind;
                            port;
                            transport;
                            group = "本机";
                            region = "";
                            ms = 0;
                            speed = 0;
                            alive = true;
                            eligible = true;
                          }
                  | _ -> None)
                outbounds
          | _ -> []))

(* Restart sing-box from the saved config, re-probe the node table and
   re-sort it. This is what /breaklimit-start does once the binary is
   present, so a /breaklimit-kill followed by /breaklimit-start is a
   clean full reset. *)
let restart_and_reprobe () =
  match Breaklimit_common.find_sing_box () with
  | None -> "sing-box 未安装"
  | Some bin -> (
      let port, api_port = saved_ports () in
      match (port, api_port) with
      | Some port, Some api_port -> (
          let config_path =
            Filename.concat (Breaklimit_common.state_dir ()) "sing-box.json"
          in
          if
            Breaklimit_common.start_sing_box_process bin config_path port
              api_port
          then begin
            (* Rebuild the identity table when the state file lost it
               (kill cleared it): the config knows every node. *)
            let state = Breaklimit_common.read_state () in
            if state.Breaklimit_common.nodes = [] then
              Breaklimit_common.write_state
                { state with Breaklimit_common.nodes = nodes_from_config () };
            let state = reprobe () in
            Printf.sprintf "sing-box 已重启 (:%d/api :%d)，%d 个节点" port
              api_port (List.length state.Breaklimit_common.nodes)
          end
          else "sing-box 启动失败（见 sing-box.log）")
      | _ -> "没有已保存的 sing-box 配置")

let start_run _ =
  record (fun s -> { s with enabled = true; exhausted = [] });
  match Breaklimit_common.find_sing_box () with
  | Some _ -> Ok [ "breaklimit: 已开启 · " ^ restart_and_reprobe () ]
  | None ->
      if
        dialog_confirm ~title:"sing-box 未安装"
          ~message:
            "breaklimit 需要 sing-box 才能切换节点。现在下载安装到 \
             ~/.local/state/opencode/singbox-rotate/bin ？"
          ~confirm_label:"安装" ~cancel_label:"取消" ()
      then
        match Breaklimit_common.install_sing_box () with
        | Some bin ->
            Ok
              [
                "breaklimit: 已开启，sing-box 安装于 " ^ bin
                ^ " · " ^ restart_and_reprobe ();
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

let cmd_kill =
  {
    (default_tui_command ~key:"breaklimit.kill") with
    id = Some "breaklimit.kill";
    title = Some "Breaklimit kill";
    description = Some "Kill all sing-box processes";
    slash_name = Some "breaklimit-kill";
    run =
      (fun _ ->
        let killed = Breaklimit_common.kill_own_sing_box () in
        Ok
          [
            Printf.sprintf "breaklimit: 已停止自有 sing-box 进程 (%s)"
              (if killed then "已终止" else "未在运行");
          ]);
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
             (* Only eligible-and-alive nodes are candidates; dead
                or region-excluded entries are displayed but never
                landed on by /breaklimit-next. *)
             let candidates =
               List.filter (fun (n : node) -> n.eligible && n.alive) nodes
             in
             (match candidates with
              | [] -> ()
              | _ ->
                  let idx =
                    let rec find i = function
                      | [] -> 0
                      | (node : node) :: _ when node.tag = state.current -> i
                      | _ :: rest -> find (i + 1) rest
                    in
                    find 0 candidates
                  in
                  let next =
                    List.nth candidates ((idx + 1) mod List.length candidates)
                  in
                  if next.tag <> "" then
                    ignore (clash_put_pool ~api_port:state.api_port next.tag);
                  ignore
                    (update_state (fun s ->
                         {
                           s with
                           current = next.tag;
                           current_ms = next.ms;
                           exhausted = [];
                           index = br_index nodes next.tag;
                         }))));
        Ok [ status_text (read_state ()) ]);
  }

(* Non-blocking dialog.show: fire and forget, the host presents
   it after the dispatch completes. Used for the status window so
   the pretty table is not squashed into a toast line. *)
(* Blocking dialog.select: the host renders a real scrollable,
   searchable list (DialogSelect) and answers dialog_result with the
   chosen option index. This is the native panel, so long node lists
   scroll instead of overflowing. *)
let dialog_select ~title ~options ~current =
  incr dialog_seq;
  let seq = !dialog_seq in
  emit
    (Json.Object
       [
         ("type", Json.String "dialog");
         ("seq", Json.Number (string_of_int seq));
         ("kind", Json.String "select");
         ("title", Json.String title);
         ("placeholder", Json.String "搜索节点");
         ("currentIndex", Json.Number (string_of_int current));
         ( "options",
           Json.Array
             (List.map
                (fun (title, description) ->
                  Json.Object
                    ([ ("title", Json.String title) ]
                    @
                    match description with
                    | Some d ->
                        [ ("description", Json.String d) ]
                    | None -> []))
                options) );
       ]);
  let rec await () =
    match input_line stdin with
    | exception End_of_file -> None
    | line -> (
        match Json.parse line with
        | Ok json
          when Json.find "type" json = Some (Json.String "dialog_result")
               && Json.find "seq" json
                  = Some (Json.Number (string_of_int seq)) -> (
            match Json.find "value" json with
            | Some (Json.Number n) -> int_of_string_opt n
            | _ -> None)
        | Ok _ -> await ()
        | Error _ -> await ())
  in
  await ()

(* One line per node for the select panel: status mark, name, group,
   type/transport, address, latency, speed. *)
let node_option (state : Breaklimit_common.state) (n : Breaklimit_common.node) =
  let mark =
    if n.tag = state.current then "▶ "
    else if not n.eligible then "⊘ "
    else if not n.alive then "✕ "
    else if List.mem n.tag state.exhausted then "· "
    else "  "
  in
  let kind =
    if n.transport = "" || n.transport = "tcp" then n.kind
    else n.kind ^ "/" ^ n.transport
  in
  let latency =
    if not n.eligible then "已排除"
    else if not n.alive then "不可用"
    else if n.ms > 0 then Printf.sprintf "%dms" n.ms
    else "未测速"
  in
  ( mark ^ (if n.name = "" then n.tag else n.name),
    Some
      (Printf.sprintf "%s · %s · %s · %s · %s"
         (if n.group = "" then "-" else n.group)
         (if n.region = "" then "-" else n.region)
         kind (Breaklimit_common.endpoint n) latency
      ^ (if n.speed > 0 then " · " ^ Breaklimit_common.pretty_speed n.speed
         else "")) )

let cmd_status =
  {
    (default_tui_command ~key:"breaklimit.status") with
    id = Some "breaklimit.status";
    title = Some "Breaklimit status";
    description = Some "Show rotation state";
    slash_name = Some "breaklimit-status";
    run =
      (fun _ ->
        let open Breaklimit_common in
        let state = read_state () in
        if state.nodes = [] then
          Ok [ "breaklimit: 节点表为空，先 /breaklimit-restart 拉取节点" ]
        else begin
          let options =
            ("测速并重排（保留死节点）", Some "重新探测所有节点并按延迟排序")
            :: List.map (node_option state) state.nodes
          in
          let current =
            let rec find i = function
              | [] -> 0
              | (n : node) :: _ when n.tag = state.current -> i + 1
              | _ :: rest -> find (i + 1) rest
            in
            find 0 state.nodes
          in
          match dialog_select ~title:"breaklimit 节点" ~options ~current with
          | Some 0 ->
              let updated = reprobe () in
              Ok
                [
                  Printf.sprintf "breaklimit: 已重新测速，%d 个节点（%d 可用）"
                    (List.length updated.nodes)
                    (List.length
                       (List.filter
                          (fun (n : node) -> n.eligible && n.alive)
                          updated.nodes));
                ]
          | Some choice -> (
              match List.nth_opt state.nodes (choice - 1) with
              | Some target ->
                  if target.tag <> "" then
                    ignore (clash_put_pool ~api_port:state.api_port target.tag);
                  let index =
                    let rec find i = function
                      | [] -> 0
                      | (n : node) :: _ when n.tag = target.tag -> i + 1
                      | _ :: rest -> find (i + 1) rest
                    in
                    find 0 state.nodes
                  in
                  ignore
                    (Breaklimit_common.update_state (fun s ->
                         {
                           s with
                           current = target.tag;
                           current_ms = target.ms;
                           exhausted = [];
                           index;
                         }));
                  Ok
                    [
                      Printf.sprintf "breaklimit: 已切换到 %s (%dms)"
                        target.name target.ms;
                    ]
              | None -> Ok [ "breaklimit: 未选择" ])
          | None -> Ok [ "breaklimit: 已取消" ]
        end);
  }

(* /breaklimit-restart = /breaklimit-kill then /breaklimit-start:
   kill every sing-box, clear the node table, then restart from the
   saved config and re-probe. *)
let cmd_restart =
  {
    (default_tui_command ~key:"breaklimit.restart") with
    id = Some "breaklimit.restart";
    title = Some "Breaklimit restart";
    description = Some "Kill sing-box and start again (kill + start)";
    slash_name = Some "breaklimit-restart";
    run =
      (fun _ ->
        let killed = Breaklimit_common.kill_own_sing_box () in
        (* Keep the node identity table (tags do not change across a
           restart) and let the re-probe refresh latency/speed; only
           the runtime marks are reset. Clearing nodes here would
           make reprobe return early on an empty table. *)
        record (fun s ->
            { s with
              enabled = true;
              current = "";
              current_ms = 0;
              exhausted = [];
            });
        Ok
          [
            Printf.sprintf "breaklimit: %s · %s"
              (if killed then "已停止自有 sing-box" else "无自有 sing-box 在运行")
              (restart_and_reprobe ());
          ]);
  }

let cmd_probe =
  {
    (default_tui_command ~key:"breaklimit.probe") with
    id = Some "breaklimit.probe";
    title = Some "Breaklimit probe";
    description = Some "Re-measure every node (never clears the table)";
    slash_name = Some "breaklimit-probe";
    run =
      (fun _ ->
        let state = Breaklimit_common.read_state () in
        if state.Breaklimit_common.nodes = [] then
          Ok [ "breaklimit: 节点表为空，先 /breaklimit-restart 拉取节点" ]
        else begin
          let updated = reprobe () in
          Ok
            [
              Printf.sprintf "breaklimit: 已重新测速，%d 个节点"
                (List.length updated.Breaklimit_common.nodes);
            ]
        end);
  }

(* Composer marker: br-<N> for the node in use, right after the
   thinking/variant indicator area (prompt.footer.status is the
   inline status slot of the prompt footer row). Only shown while
   breaklimit is enabled and a node is selected. *)
let marker_text () =
  let state = Breaklimit_common.read_state () in
  if (not state.Breaklimit_common.enabled) || state.index <= 0 then ""
  else Printf.sprintf "br-%d" state.index

let slot_texts_now () =
  [
    ( "append",
      "sidebar.content",
      "breaklimit: /breaklimit-start · /breaklimit-next · /breaklimit-status · /breaklimit-stop" );
    ( "append", "prompt.footer.status", marker_text () );
  ]

let () =
  serve_tui
    {
      id = "singbox-rotate.tui";
      commands = [ cmd_start; cmd_kill; cmd_restart; cmd_stop; cmd_next; cmd_status; cmd_probe ];
      toasts = [];
      slots = [ "append:sidebar.content"; "append:prompt.footer.status" ];
      slot_texts = slot_texts_now ();
      slot_texts_fn = Some slot_texts_now;
      on_cleanup = (fun () -> ());
    }

(* priten-rule tui part: shell only (user 2026-12-29).
   One command /priten-rule opens a panel that states
   plainly there is currently no function and that
   auto-follow-up （自动追问） is coming in a later
   section. No fake buttons, no on/off switch, no blue P
   indicator (removed, so /icon-mean no longer lists it),
   no config/state file access. Old subcommands answer
   with an explicit "deleted" error instead of silently
   doing nothing. *)
open Plugin_sdk

let show_shell () =
  dialog_alert ~title:"priten-rule" ~message:Priten_common.shell_text
    ();
  Ok []

let removed_words =
  [ "on"; "off"; "agents"; "threshold"; "model"; "auto-spawn" ]

let command args =
  let args = String.trim args in
  let lower = String.lowercase_ascii args in
  let first_word =
    match String.split_on_char ' ' lower with
    | word :: _ -> word
    | [] -> ""
  in
  if lower = "" || lower = "status" then show_shell ()
  else if List.mem first_word removed_words then
    Error (Priten_common.removed_message first_word)
  else Error Priten_common.usage

let panel () =
  let rows =
    [
      ( "当前无功能（安全壳）",
        "不计数、不停止、不写 HANDOFF.md、不生成 AGENTS.md" );
      ( "自动追问即将到来",
        "后续小节实现；现在没有可设置的项，不留假按钮" );
      ("Back", "");
    ]
  in
  match
    dialog_select ~title:"priten-rule"
      (List.map
         (fun (title, desc) -> dialog_option ~description:desc title)
         rows)
  with
  | Some 0 | Some 1 -> show_shell ()
  | _ -> Ok []

let () =
  serve_tui
    {
      id = "priten-rule";
      commands =
        [
          {
            (default_tui_command ~key:"priten-rule") with
            id = Some "priten-rule";
            title = Some "priten-rule";
            description =
              Some
                "当前无功能（安全壳）：旧计数/交接/AGENTS.md \
                 已删除，自动追问即将到来";
            slash_name = Some "priten-rule";
            slash_arguments = true;
            run =
              (fun input ->
                try
                  match input with
                  | None | Some "" -> panel ()
                  | Some args -> command args
                with exn -> Error (Printexc.to_string exn));
          };
        ];
      toasts = [];
      slots = [];
      slot_texts = [];
      on_cleanup = (fun () -> ());
    }

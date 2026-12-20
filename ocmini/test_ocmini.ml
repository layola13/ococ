let check name cond =
  if not cond then begin
    Printf.eprintf "FAIL %s\n" name;
    exit 1
  end

open Ocaml_opencode_lib

let () =
  let p = Ocmini_cmd.parse in
  check "model-zh-prompt"
    (p "切换到 muse ember 模型" = Ocmini_cmd.Prompt "切换到 muse ember 模型");
  check "model-zh2-prompt" (p "用 iceman 模型" = Ocmini_cmd.Prompt "用 iceman 模型");
  check "model-en-prompt"
    (p "switch to ember model" = Ocmini_cmd.Prompt "switch to ember model");
  check "model-slash" (p "/model ember" = Ocmini_cmd.Switch_model "ember");
  check "dir-zh-prompt"
    (p "工作目录切换到 /tmp/proj" = Ocmini_cmd.Prompt "工作目录切换到 /tmp/proj");
  check "dir-cd-prompt" (p "cd ~/work" = Ocmini_cmd.Prompt "cd ~/work");
  check "dir-not-model-prompt"
    (p "切换到目录 /tmp" = Ocmini_cmd.Prompt "切换到目录 /tmp");
  check "agent-prompt"
    (p "切换到 plan agent" = Ocmini_cmd.Prompt "切换到 plan agent");
  check "new-prompt" (p "新会话" = Ocmini_cmd.Prompt "新会话");
  check "compact-prompt" (p "压缩上下文" = Ocmini_cmd.Prompt "压缩上下文");
  check "exit-prompt" (p "退出" = Ocmini_cmd.Prompt "退出");
  check "help-prompt" (p "帮助" = Ocmini_cmd.Prompt "帮助");
  check "status-prompt" (p "当前状态" = Ocmini_cmd.Prompt "当前状态");
  check "prompt"
    (p "帮我写一个排序函数" = Ocmini_cmd.Prompt "帮我写一个排序函数");
  check "prompt-en"
    (p "explain this code" = Ocmini_cmd.Prompt "explain this code");
  (* fuzzy model match *)
  let cands =
    [
      {
        Ocmini_cmd.provider_id = "opencode";
        model_id = "muse-ember-1.1-free";
        name = "Muse Ember 1.1 Free";
      };
      {
        Ocmini_cmd.provider_id = "opencode";
        model_id = "iceman-free";
        name = "Iceman Free";
      };
      {
        Ocmini_cmd.provider_id = "edenai";
        model_id = "ember-1";
        name = "Ember-1";
      };
      {
        Ocmini_cmd.provider_id = "openai";
        model_id = "gpt-5";
        name = "GPT-5";
      };
    ]
  in
  (match Ocmini_cmd.match_model "ember" cands with
   | Some c -> check "match-ember" (c.model_id = "muse-ember-1.1-free")
   | None -> check "match-ember" false);
  (match Ocmini_cmd.match_model "muse ember" cands with
   | Some c -> check "match-muse-ember" (c.model_id = "muse-ember-1.1-free")
   | None -> check "match-muse-ember" false);
  (match Ocmini_cmd.match_model "iceman" cands with
   | Some c -> check "match-iceman" (c.model_id = "iceman-free")
   | None -> check "match-iceman" false);
  check "match-none" (Ocmini_cmd.match_model "zzzz" cands = None);
  (* error explanations: never a bare code, always what/why/fix+raw *)
  let e = Ocmini_error.explain in
  let has s sub = Ocmini_error.contains s sub in
  let free = e "FreeUsageLimitError status 429 retryAfterMs 3600000" in
  check "err-free-what" (has free "免费模型额度用完了");
  check "err-free-reset" (has free "60 分钟");
  check "err-free-raw" (has free "原始错误");
  check "err-401" (has (e "401 Unauthorized") "身份验证没通过");
  check "err-proxy" (has (e "ERR_PROXY_TUNNEL connect failed") "代理");
  check "err-timeout" (has (e "ETIMEDOUT: connect") "超时");
  check "err-dns" (has (e "ENOTFOUND opencode.ai") "域名解析失败");
  check "err-5xx" (has (e "503 Service Unavailable") "服务端自己出故障");
  check "err-enoent" (has (e "ENOENT: no such file") "不存在");
  check "err-unknown" (has (e "weird boom") "原始错误：weird boom");
  check "model-polite"
    (p "请帮我切换到 ember 模型" = Ocmini_cmd.Prompt "请帮我切换到 ember 模型");
  check "model-ba"
    (p "把模型换成 iceman" = Ocmini_cmd.Prompt "把模型换成 iceman");
  check "model-gaiyong"
    (p "改用 ember" = Ocmini_cmd.Prompt "改用 ember");
  check "model-en2"
    (p "switch model to ember" = Ocmini_cmd.Prompt "switch model to ember");
  check "model-use-model"
    (p "use model ember" = Ocmini_cmd.Prompt "use model ember");
  check "variant"
    (p "思考强度 high" = Ocmini_cmd.Prompt "思考强度 high");
  check "variant2"
    (p "思考强度调到 low" = Ocmini_cmd.Prompt "思考强度调到 low");
  check "list-models-prompt" (p "有哪些模型" = Ocmini_cmd.Prompt "有哪些模型");
  check "list-agents-prompt" (p "有哪些agent" = Ocmini_cmd.Prompt "有哪些agent");
  check "thinking-off-prompt" (p "隐藏思考" = Ocmini_cmd.Prompt "隐藏思考");
  check "tools-on-prompt" (p "显示工具" = Ocmini_cmd.Prompt "显示工具");
  (* current provider wins over the free bonus on ties *)
  let cands2 =
    {
      Ocmini_cmd.provider_id = "mock";
      model_id = "alpha-model";
      name = "Alpha Model";
    }
    :: {
         Ocmini_cmd.provider_id = "opencode";
         model_id = "seaglass-alpha-free";
         name = "Seaglass Alpha Free";
       }
    :: cands
  in
  (match
     Ocmini_cmd.match_model ~current_provider:"mock" "alpha" cands2
   with
   | Some c -> check "match-current-provider" (c.provider_id = "mock")
   | None -> check "match-current-provider" false);
  (* slash commands share the same core API as dialogue commands *)
  check "slash-model" (p "/model ember" = Ocmini_cmd.Switch_model "ember");
  check "slash-model-bare" (p "/model" = Ocmini_cmd.List_models);
  check "slash-agent" (p "/agent plan" = Ocmini_cmd.Switch_agent "plan");
  check "slash-agent-bare" (p "/agent" = Ocmini_cmd.List_agents);
  check "slash-variant"
    (p "/variant high" = Ocmini_cmd.Switch_variant "high");
  check "slash-cd" (p "/cd /tmp" = Ocmini_cmd.Switch_dir "/tmp");
  check "slash-new" (p "/new" = Ocmini_cmd.New_session);
  check "slash-compact" (p "/compact" = Ocmini_cmd.Compact);
  check "slash-help" (p "/help" = Ocmini_cmd.Help);
  check "slash-status" (p "/status" = Ocmini_cmd.Status);
  check "slash-q" (p "/q" = Ocmini_cmd.Exit);
  check "slash-thinking" (p "/thinking off" = Ocmini_cmd.Set_thinking false);
  check "slash-tools" (p "/tools on" = Ocmini_cmd.Set_tools true);
  (* placeholder: empty input shows muted hint, typing hides it *)
  let state = Mini.create (Session.create "ses_placeholder") in
  let empty = Mini.ocmini_input_line ~width:80 state in
  check "placeholder-shown" (has empty "Ask anything, / for commands");
  check "placeholder-hint" (has empty "切换到 ember 模型");
  check "placeholder-muted" (has empty "\027[");
  let typed = { state with Mini.input = "hi" } in
  let line = Mini.ocmini_input_line ~width:80 typed in
  check "placeholder-hidden" (not (has line "Ask anything"));
  check "placeholder-typed" (has line "> hi");
  (* simplified mappings of TUI dialogs/panels *)
  check "goal-set-prompt" (p "设置目标 修完所有测试" = Ocmini_cmd.Prompt "设置目标 修完所有测试");
  check "goal-slash" (p "/goal ship it" = Ocmini_cmd.Goal_set "ship it");
  check "goal-view-prompt" (p "查看目标" = Ocmini_cmd.Prompt "查看目标");
  check "goal-bare" (p "/goal" = Ocmini_cmd.Goal_view);
  check "goal-pause-prompt" (p "暂停目标" = Ocmini_cmd.Prompt "暂停目标");
  check "goal-resume" (p "/goal resume" = Ocmini_cmd.Goal_resume);
  check "goal-clear-prompt" (p "清除目标" = Ocmini_cmd.Prompt "清除目标");
  check "sessions-prompt" (p "会话列表" = Ocmini_cmd.Prompt "会话列表");
  check "sessions-slash-gone" (p "/sessions" = Ocmini_cmd.Prompt "/sessions");
  check "session-slash-gone"
    (p "/session 2" = Ocmini_cmd.Prompt "/session 2");
  check "resume-slash-gone" (p "/resume" = Ocmini_cmd.Prompt "/resume");
  check "switch-session-prompt" (p "切换到会话 2" = Ocmini_cmd.Prompt "切换到会话 2");
  check "rename" (p "/rename 新标题" = Ocmini_cmd.Rename_session "新标题");
  check "fork-gone" (p "/fork" = Ocmini_cmd.Prompt "/fork");
  check "undo-prompt" (p "撤销" = Ocmini_cmd.Prompt "撤销");
  check "redo" (p "/redo" = Ocmini_cmd.Redo);
  check "copy" (p "/copy" = Ocmini_cmd.Copy_last);
  check "export-prompt" (p "导出会话" = Ocmini_cmd.Prompt "导出会话");
  check "timeline" (p "/timeline" = Ocmini_cmd.Timeline);
  check "find" (p "/find needle" = Ocmini_cmd.Find_in_session "needle");
  check "usage-prompt" (p "用量" = Ocmini_cmd.Prompt "用量");
  check "mcps" (p "/mcps" = Ocmini_cmd.List_mcps);
  check "plugins-prompt" (p "插件列表" = Ocmini_cmd.Prompt "插件列表");
  check "skills" (p "/skills" = Ocmini_cmd.List_skills);
  check "themes" (p "/themes" = Ocmini_cmd.List_themes);
  check "connect" (p "/connect" = Ocmini_cmd.Connect None);
  check "diff" (p "/diff" = Ocmini_cmd.Diff);
  check "todo-prompt" (p "待办" = Ocmini_cmd.Prompt "待办");
  check "jobs-prompt" (p "后台任务" = Ocmini_cmd.Prompt "后台任务");
  check "subagents-prompt" (p "子会话" = Ocmini_cmd.Prompt "子会话");
  check "settings" (p "/settings" = Ocmini_cmd.Settings);
  check "btw" (p "/btw why" = Ocmini_cmd.Btw "why");
  (* dialogue settings go to the model: branch talk is a prompt,
   never a model switch *)
  check "branch-not-model"
    (p "目前的分支是什么分支，换到主"
     = Ocmini_cmd.Prompt "目前的分支是什么分支，换到主");
  check "unknown-slash-prompt"
    (p "/frobnicate x" = Ocmini_cmd.Prompt "/frobnicate x");
  (* settings tools injected for ocmini only *)
  check "tools-switch-model"
    (List.mem "switch_model" Ocmini_tools.names);
  check "tools-list-models" (List.mem "list_models" Ocmini_tools.names);
  check "tools-status" (List.mem "status" Ocmini_tools.names);
  check "tools-count" (List.length Ocmini_tools.definitions >= 10);
  check "tools-no-list-sessions"
    (not (List.mem "list_sessions" Ocmini_tools.names));
  check "tools-no-switch-session"
    (not (List.mem "switch_session" Ocmini_tools.names));
  check "tools-new-session" (List.mem "new_session" Ocmini_tools.names);
  check "tools-one-conversation"
    (has Ocmini_tools.instruction "exactly one conversation");
  check "tools-instruction"
    (has Ocmini_tools.instruction "switch_model"
     && has Ocmini_tools.instruction "git branch");
  (* single conversation: archive_and_reset keeps the same id and
     selection, empties history, archived copy keeps the transcript *)
  let sess =
    Session.create ~title:"t" ~agent:"plan"
      ~model:{ Message.id = "m1"; providerID = "p1"; variant = None }
      "ses_ocmini"
  in
  ignore
    (Session.add_message sess
       (Message.user "hello one"));
  let archived = Session.archive_and_reset sess in
  check "reset-same-id" (sess.Session.id = "ses_ocmini");
  check "reset-empty" (Session.count sess = 0);
  check "reset-keeps-model"
    (match sess.Session.model with
     | Some m -> m.Message.id = "m1" && m.Message.providerID = "p1"
     | None -> false);
  check "reset-keeps-agent" (sess.Session.agent = Some "plan");
  check "reset-title-cleared" (sess.Session.title = None);
  check "archive-new-id" (archived.Session.id <> "ses_ocmini");
  check "archive-has-history" (Session.count archived = 1);
  check "archive-archived" (archived.Session.time_archived <> None);

  (* --- pluginaudit-mini waterfall checklist (plugin mode) --- *)
  let base =
    {
      (Mini.create (Session.create "ses_audit")) with
      Mini.provider = "mock";
      model = "mock-1";
      agent = "build";
    }
  in
  (* thinking: reasoning entry only when shown, Thinking: mark *)
  let assistant_msg =
    Message.assistant ~agent:"build"
      ~model:{ Message.id = "mock-1"; providerID = "mock"; variant = None }
      [
        Message.Reasoning
          {
            text = "pondering";
            native = None;
            time_created = None;
            time_completed = None;
          };
        Message.Text { text = "answer"; native = None };
      ]
  in
  let shown =
    Mini.entries_of_message
      { Mini.default_options with Mini.thinking_show = true }
      assistant_msg
  in
  check "thinking-shown"
    (List.exists
       (fun (e : Mini.entry) ->
         e.kind = Mini.Reasoning && has e.text "Thinking: pondering")
       shown);
  let hidden =
    Mini.entries_of_message
      { Mini.default_options with Mini.thinking_show = false }
      assistant_msg
  in
  check "thinking-hidden"
    (not
       (List.exists
          (fun (e : Mini.entry) -> e.kind = Mini.Reasoning)
          hidden));
  (* token: format + per-turn summary carries totals *)
  let tokens =
    {
      Message.input = 9.;
      output = 4.;
      reasoning = 3.;
      cache_read = 2.;
      cache_write = 0.;
    }
  in
  check "token-format"
    (Mini_live.format_tokens tokens
     = "in 9 \xc2\xb7 out 4 \xc2\xb7 reasoning 3 \xc2\xb7 cache 2/0");
  let live =
    Mini_live.create
      ~options:
        {
          Mini.default_options with
          Mini.show_tokens = true;
          thinking_show = true;
        }
      (Session.create "ses_audit_tokens")
  in
  (match
     Mini_live.turn_summary_entry ~tokens
       { live with Mini_live.started_at = Some 0. }
       ~now:1.
   with
   | [ entry ] -> check "token-summary" (has entry.text "in 9")
   | _ -> check "token-summary" false);
  (* Working yoyo: . .. ... .. cycle *)
  let working now =
    String.trim
      (Mini.ocmini_working_line ~width:20 ~now ~label:"Working")
  in
  check "working-yoyo"
    (working 0. = "Working." && working 0.4 = "Working.."
     && working 0.7 = "Working..." && working 1.1 = "Working.."
     && working 1.4 = "Working.");
  (* input row: one physical line, newline flattened, long input
     scrolls to cursor (footer dedup) *)
  let multiline = { base with Mini.input = "line1\nline2"; cursor = 11 } in
  let line = Mini.ocmini_input_line ~width:40 multiline in
  check "input-multiline-one-line"
    (not (String.contains line '\n') && has line "line1" && has line "line2");
  let long =
    {
      base with
      Mini.input = String.make 60 'a' ^ "TAIL";
      cursor = 64;
    }
  in
  let line = Mini.ocmini_input_line ~width:30 long in
  check "input-long-tail-visible" (has line "TAIL");
  check "input-long-cursor-in-row"
    (Mini.ocmini_input_cursor_col ~width:30 long < 30);
  check "input-cursor-empty" (Mini.ocmini_input_cursor_col ~width:30 base = 2);
  (* footer: tokens survive narrow width + deep cwd; notice,
     pending and exit hint surface; shell mode labelled *)
  let footer ?(pending = 0) ?(width = 60) state =
    Mini.ocmini_footer_line ~width ~prefix:""
      ~directory:"/home/user/workspace/deep/project/dir"
      ~tokens:(Mini_live.format_tokens tokens) ~pending state
  in
  let narrow = footer base in
  check "footer-token-not-truncated" (has narrow "cache 2/0");
  check "footer-model-agent"
    (has narrow "mock/mock-1" && has narrow "build");
  check "footer-notice"
    (has (footer { base with Mini.notice = "interrupting" }) "interrupting");
  check "footer-pending" (has (footer ~pending:2 base) "2 pending");
  check "footer-exit-hint"
    (has (footer { base with Mini.exit_armed = true }) "ctrl+c again");
  check "footer-shell"
    (has (footer ~width:100 { base with Mini.mode = Mini.Shell }) "Shell");
  check "footer-variant"
    (has (footer ~width:100 { base with Mini.variant = Some "high" })
       "mock/mock-1#high");
  (* esc semantics at the pure step: running arms then
     interrupts; idle clears armed hints *)
  let running = { base with Mini.phase = Mini.Running } in
  let armed, action = Mini.step running Mini.Escape in
  check "esc-arm" (armed.Mini.interrupt_armed && action = Mini.Continue);
  let _state, action = Mini.step armed Mini.Escape in
  check "esc-interrupt" (action = Mini.Interrupt);
  (* permission blocker: footer rows, digit allow-once,
     esc -> reject stage -> enter rejects *)
  let perm_request : Permission.request =
    {
      id = "per_1";
      session_id = "ses_audit";
      action = "shell";
      resources = [ "echo hi" ];
      save = Some [ "*" ];
      source = None;
      message = None;
      required = true;
      metadata = [];
      metadata_json = None;
      tool_name = None;
      tool_input = None;
      scope = None;
      files = None;
    }
  in
  let perm_state =
    Mini_live.request_permission
      (Mini_live.create (Session.create "ses_audit_perm"))
      perm_request
  in
  let perm_footer =
    String.concat "\n"
      (Mini_live.footer_lines ~width:80 ~height:24 perm_state)
  in
  check "permission-footer"
    (has perm_footer "Permission required: shell"
     && has perm_footer "Allow once" && has perm_footer "Reject");
  let _state, action = Mini_live.step_key perm_state (Mini.Char "1") in
  check "permission-digit-once"
    (match action with
     | Mini_live.Permission_reply reply ->
         reply.Mini_service.decision = Permission.Once
     | _ -> false);
  let rejecting, _ = Mini_live.step_key perm_state Mini.Escape in
  let _state, action = Mini_live.step_key rejecting Mini.Enter in
  check "permission-esc-reject"
    (match action with
     | Mini_live.Permission_reply reply ->
         reply.Mini_service.decision = Permission.Reject
     | _ -> false);
  (* question blocker: options footer, down+enter answers,
     esc cancels *)
  let question_field : Form_present.field =
    {
      key = "color";
      title = Some "Color";
      description = None;
      type_ = "string";
      required = true;
      custom = true;
      default = None;
      options =
        [ ("Red", "Red", Some "warm"); ("Blue", "Blue", Some "cool") ];
    }
  in
  let question_state =
    {
      (Mini_live.create (Session.create "ses_audit_q")) with
      Mini_live.form_view =
        Some
          (Form_present.create_view ~title:"Pick a color?"
             ~fields:[ question_field ]);
    }
  in
  let question_footer =
    String.concat "\n"
      (Mini_live.footer_lines ~width:80 ~height:24 question_state)
  in
  check "question-footer"
    (has question_footer "Pick a color?" && has question_footer "Red"
     && has question_footer "Blue");
  let moved, _ = Mini_live.step_key question_state Mini.Down in
  let _state, action = Mini_live.step_key moved Mini.Enter in
  check "question-answer"
    (match action with
     | Mini_live.Form_outcome (Form_present.Answered answers) ->
         List.assoc_opt "color" answers = Some (Json.String "Blue")
     | _ -> false);
  let _state, action = Mini_live.step_key question_state Mini.Escape in
  check "question-esc-cancel"
    (action = Mini_live.Form_outcome Form_present.Cancelled);
  (* goal / agent / model dialogue settings surface *)
  check "goal-tool" (List.mem "goal" Ocmini_tools.names);
  check "agent-tool" (List.mem "switch_agent" Ocmini_tools.names);
  check "thinking-tool" (List.mem "set_thinking" Ocmini_tools.names);
  check "goal-pause-slash" (p "/goal pause" = Ocmini_cmd.Goal_pause);
  check "goal-clear-slash" (p "/goal clear" = Ocmini_cmd.Goal_clear);
  check "variant-slash2" (p "/variant high" = Ocmini_cmd.Switch_variant "high");
  check "mini-mode-slash" (p "/mini-mode" = Ocmini_cmd.Mode_switch "mini");
  check "opencode-slash" (p "/opencode" = Ocmini_cmd.Mode_switch "opencode");
  print_endline "test_ocmini ok"

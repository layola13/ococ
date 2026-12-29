open Ocaml_opencode_lib

(* Mid-turn slash classification (user 2026-12-29): commands that
   do not affect the conversation take effect immediately while
   streaming; turn-dependent ones queue with a label for the
   explicit queued notice. *)

let failures = ref []

let check name condition =
  if condition then Printf.printf "ok: %s\n%!" name
  else begin
    Printf.printf "FAIL: %s\n%!" name;
    failures := name :: !failures
  end

let imm action = Tui_app.mid_turn_action_immediate action
let cmd c = Tui_app.Command c

let () =
  List.iter
    (fun c ->
      check ("immediate " ^ c) (imm (cmd c)))
    [
      "memory:status"; "memory:on"; "memory:off"; "fps:status";
      "fps:on"; "fps:off"; "btw:why"; "plugin.command:cxu.git\n";
      "plugin.command:swarm\n"; "model.favorite:p/m";
      "dialog.plugins.check"; "location.reload"; "service.restart";
      "session.terminal"; "terminal.toggle"; "goal:pause";
    ];
  List.iter
    (fun c ->
      check ("queued " ^ c) (not (imm (cmd c))))
    [ "session.compact"; "terminal.suspend" ];
  check "queued label compact"
    (Tui_app.mid_turn_queued_label (cmd "session.compact")
     = "Compaction");
  check "immediate connect"
    (imm (Tui_app.Connect_selected "anthropic"));
  check "immediate mcp toggle" (imm (Tui_app.Mcp_toggle "srv"));
  check "immediate rename"
    (imm (Tui_app.Rename_submit ("ses_1", "title")));
  check "immediate stash pop" (imm Tui_app.Stash_pop);
  check "immediate editor dispatch (wiring queues + notices)"
    (imm (Tui_app.Open_editor "draft"));
  check "queued exit" (not (imm Tui_app.Exit));
  check "queued delete" (not (imm (Tui_app.Session_delete "ses_1")));
  check "queued cd" (not (imm (Tui_app.Cd_directory "/tmp")));
  if !failures <> [] then exit 1 else print_endline "ALL PASS"

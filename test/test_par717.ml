(* par717: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run, reference tree untouched).

   Gap fixed (mini failed tool tone, the par709 leftover):
   mini/scrollback.shared.ts entryFailed paints a tool commit
   whose toolState / part.state.status is "error" in
   theme.error.body + TextAttributes.BOLD, ahead of the tool
   and phase-final arms. ococ's entry model has no toolState
   field, but both tool-entry construction sites (replay
   entries_of_message, live entries_of_content) already carry
   the state in entry.detail as tool_detail's appended
   "_status", after the input fields. Mini.entry_failed reads
   that last "_status" (an input field of the same name can
   neither spoof nor mask the outcome), and entry_lines /
   Mini_service.paint_entry now paint failed tools bold error.

   Rescanned without a further provable gap: sidebar
   {context,limit,mcp,todo,footer}.tsx, routes/session/
   {sidebar,form,permission}.tsx, feature-plugins/system/
   diff-viewer{,-file-tree,-file-menu,-image}.tsx +
   diff-viewer-file-tree-utils.ts, util/{diff,form,permission,
   todo,usage-limits}.ts, mini/{form.shared,footer.width,
   permission.shared,scrollback.shared}.ts and
   context/storage.tsx. On the last: storage.memory is
   ephemeral in-process state ("gone when the TUI exits"), so
   diff memory.source correctly does NOT persist across
   restarts; ococ keeping the switched source only in running
   state (par705) already matches, and the pin below records
   that a fresh start falls back to config, not to a stored
   switch. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par717: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let theme = Tui_theme.default

let error_state ?(input = []) () =
  Message.Error
    {
      input;
      error =
        {
          Message.type_ = "tool_error";
          message = "boom";
          status = None;
          retryAfterMs = None;
          response_body = None;
        };
      content = None;
      metadata = None;
    }

let completed_state ?(input = []) () =
  Message.Completed { input; content = []; metadata = None }

let tool_entry state =
  { Mini.kind = Mini.Tool; text = "bash"; detail = Mini.tool_detail state }

let () =
  (* entryFailed: only a tool entry in the error state *)
  check "error tool failed" (Mini.entry_failed (tool_entry (error_state ())));
  check "completed tool not failed"
    (not (Mini.entry_failed (tool_entry (completed_state ()))));
  check "running tool not failed"
    (not
       (Mini.entry_failed
          (tool_entry
             (Message.Running { input = []; metadata = []; data = None }))));
  check "streaming tool not failed"
    (not
       (Mini.entry_failed
          (tool_entry (Message.Streaming { input = "{\"command\"" }))));
  check "empty detail not failed"
    (not (Mini.entry_failed { Mini.kind = Mini.Tool; text = "bash"; detail = "" }));
  check "non-tool kind never failed"
    (not
       (Mini.entry_failed
          {
            Mini.kind = Mini.System;
            text = "bash";
            detail = Mini.tool_detail (error_state ());
          }));
  (* the appended _status decides: input cannot spoof or mask *)
  check "input _status error cannot spoof completed"
    (not
       (Mini.entry_failed
          (tool_entry
             (completed_state
                ~input:[ ("_status", Message.String "error") ]
                ()))));
  check "input _status completed cannot mask error"
    (Mini.entry_failed
       (tool_entry
          (error_state ~input:[ ("_status", Message.String "completed") ] ())));
  check "nested _status in input cannot spoof"
    (not
       (Mini.entry_failed
          (tool_entry
             (completed_state
                ~input:
                  [
                    ( "payload",
                      Message.Object [ ("_status", Message.String "error") ] );
                  ]
                ()))));
  check "malformed detail not failed"
    (not
       (Mini.entry_failed
          {
            Mini.kind = Mini.Tool;
            text = "bash";
            detail = "{\"_status\":\"error\"";
          }));
  (* replay path: entries_of_message carries the state through *)
  let message state =
    Message.assistant ~agent:"build"
      ~model:(Message.parse_model_ref "opencode/m")
      [
        Message.Tool
          {
            id = "call_1";
            name = "bash";
            executed = None;
            native = None;
            state;
            time_created = 0L;
            time_ran = None;
            time_completed = None;
          };
      ]
  in
  (match Mini.entries_of_message { Mini.default_options with Mini.tools_show = true } (message (error_state ())) with
   | [ entry ] -> check "replay error tool failed" (Mini.entry_failed entry)
   | _ -> check "replay error tool one entry" false);
  (match
     Mini.entries_of_message { Mini.default_options with Mini.tools_show = true } (message (completed_state ()))
   with
   | [ entry ] ->
       check "replay completed tool not failed" (not (Mini.entry_failed entry))
   | _ -> check "replay completed tool one entry" false);
  (* entry_lines: failed tool is bold feedback.error, a completed
     tool stays muted without bold (par709 tones) *)
  (if Sys.getenv_opt "NO_COLOR" = None then begin
     let failed = tool_entry (error_state ()) in
     (match Mini.entry_lines ~width:40 ~mono:false failed with
      | [ line ] ->
          check "failed tool bold error line"
            (contains line
               (Tui_theme.style ~fg:theme.text_feedback_error.base ~bold:true
                  "bash"));
          check "failed tool not muted"
            (not
               (contains line
                  (Tui_theme.style ~fg:theme.text_muted "bash")))
      | _ -> check "failed tool one line" false);
     let completed = tool_entry (completed_state ()) in
     match Mini.entry_lines ~width:40 ~mono:false completed with
     | [ line ] ->
         check "completed tool muted line"
           (contains line (Tui_theme.style ~fg:theme.text_muted "bash"));
         check "completed tool no bold" (not (contains line "\027[1;"))
     | _ -> check "completed tool one line" false
   end);
  (* mono scrollback stays plain even for a failed tool *)
  (match
     Mini.entry_lines ~width:40 ~mono:true (tool_entry (error_state ()))
   with
   | [ line ] -> check "mono failed tool no sgr" (not (contains line "\027["))
   | _ -> check "mono failed tool one line" false);
  (* Mini_service.paint_entry: same failed-tool tone *)
  let service_theme = Mini_service.theme_of_tui theme in
  check "paint_entry failed tool bold error"
    (Mini_service.paint_entry service_theme (tool_entry (error_state ())) "bash"
     = Tui_theme.style ~fg:theme.text_feedback_error.base ~bold:true "bash");
  check "paint_entry completed tool muted"
    (Mini_service.paint_entry service_theme (tool_entry (completed_state ()))
       "bash"
     = Tui_theme.style ~fg:theme.text_muted "bash");
  check "paint_entry failed tool disabled plain"
    (Mini_service.paint_entry ~enabled:false service_theme
       (tool_entry (error_state ())) "bash"
     = "bash");
  (* diff memory.source is ephemeral (context/storage.tsx
     memory: gone when the TUI exits): a fresh start with no
     remembered switch seeds from config, never from disk *)
  check "diff fresh start seeds config"
    (Tui_feature.diff_initial_source ~config:"working" ~has_session:true ()
     = "working");
  check "diff fresh start no config branch"
    (Tui_feature.diff_initial_source ~has_session:true () = "branch");
  print_endline "test_par717 ok"

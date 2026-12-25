(* par722: mini submitting visual + subagent inspector parity.
   Original: packages/tui/src/mini footer.view.tsx (busy
   spinner/statusline work groups, route effects),
   footer.prompt.tsx (submitting guard, steer/queue),
   footer.command.tsx RunSubagentSelectBody,
   footer.subagent.tsx inspector, ui/one-cell-motion.ts
   WORK_SPINNERS, config/keybind.ts session.child.first=down,
   session.queued_prompts=<leader>q,
   composer.subagent.interrupt=ctrl+d. *)
open Ocaml_opencode_lib
module L = Mini_live
module S = Mini_service

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then false
    else if String.sub haystack i n = needle then true
    else go (i + 1)
  in
  n = 0 || go 0

let render ?(width = 160) ?(height = 45) state =
  String.concat "\n" (L.render_lines ~width ~height state)

let options =
  {
    Mini.default_options with
    model = Some "anthropic/claude";
    directory = "/work";
    version = "2.6.6";
  }

let tab id label description status title =
  {
    S.tab_session_id = id;
    tab_label = label;
    tab_description = description;
    tab_status = status;
    tab_title = title;
  }

let entry kind text = { Mini.kind; text; detail = "" }

let () =
  (* --- work spinner frames (one-cell-motion.ts) --- *)
  let glyph name elapsed =
    Mini.work_spinner_glyph ~name ~mono:false ~elapsed_ms:elapsed
  in
  (* block-soft-slide: octant 0x14 for 5x100ms, then 0x28 *)
  assert (glyph "block-soft-slide" 0. = "\u{1fbe6}");
  assert (glyph "block-soft-slide" 499. = "\u{1fbe6}");
  assert (glyph "block-soft-slide" 500. = "\u{1fbe7}");
  assert (glyph "block-soft-slide" 1000. = "\u{1fbe6}");
  (* unknown names fall back to the default motion *)
  assert (glyph "nope" 500. = "\u{1fbe7}");
  assert (glyph "small-toggle" 0. = "\u{25ab}");
  assert (glyph "small-toggle" 320. = "\u{25aa}");
  assert (glyph "quadrant-orbit" 160. = "\u{259d}");
  assert (glyph "density-wave" 800. = "\u{2588}");
  assert (glyph "seed" 0. = "\u{25aa}");
  (* mono is SEED_MONO -\|/ at 120ms, not a still asterisk *)
  assert (Mini.work_spinner_glyph ~name:"seed" ~mono:true ~elapsed_ms:0. = "-");
  assert (
    Mini.work_spinner_glyph ~name:"seed" ~mono:true ~elapsed_ms:120. = "\\");
  assert (
    Mini.work_spinner_glyph ~name:"seed" ~mono:true ~elapsed_ms:240. = "|");
  assert (
    Mini.work_spinner_glyph ~name:"seed" ~mono:true ~elapsed_ms:480. = "-");

  (* --- subagent tab presentation (footer.command/subagent) --- *)
  let running =
    tab "ses_a" "Explore" "Inspect auth flow" S.Subagent_running None
  in
  let done_tab =
    tab "ses_b" "General" "Write migration plan" S.Subagent_completed None
  in
  let cancelled = tab "ses_c" "Explore" "" S.Subagent_cancelled (Some "Old") in
  assert (S.subagent_tab_title running = "Inspect auth flow");
  assert (S.subagent_tab_subtitle running = Some "Explore");
  assert (S.subagent_tab_title cancelled = "Old");
  assert (S.subagent_status_label S.Subagent_completed = "done");
  assert (S.subagent_status_label S.Subagent_running = "running");
  assert (S.subagent_status_icon ~mono:false S.Subagent_completed = "\u{25cf}");
  assert (S.subagent_status_icon ~mono:true S.Subagent_error = "!");
  let active_entries =
    S.subagent_panel_entries ~active:true ~current:None
      [ running; done_tab; cancelled ]
  in
  assert (List.length active_entries = 1);
  assert ((List.hd active_entries).item.display = "Inspect auth flow");
  assert ((List.hd active_entries).item.footer = Some "running");
  let inactive_entries =
    S.subagent_panel_entries ~active:false ~current:(Some "ses_b")
      [ running; done_tab; cancelled ]
  in
  assert (List.length inactive_entries = 2);
  assert ((List.hd inactive_entries).item.footer = Some "done");
  assert (List.hd inactive_entries).item.current;
  assert (S.subagent_command_row [] = None);
  (match S.subagent_command_row [ running; done_tab ] with
   | Some (footer, keywords) ->
       assert (footer = "1 active");
       assert (contains keywords "Inspect auth flow")
   | None -> assert false);
  (match S.subagent_command_row [ done_tab; cancelled ] with
   | Some (footer, _) -> assert (footer = "2 recent")
   | None -> assert false);

  (* --- live footer: tabs, statusline, menu, inspector --- *)
  let tabs =
    ref
      [
        ( running,
          [
            entry Mini.User "inspect the auth flow";
            entry Mini.Assistant "found the token check";
          ] );
        (done_tab, [ entry Mini.Assistant "migration plan draft" ]);
      ]
  in
  let interrupted = ref [] in
  L.set_subagent_hooks
    ~tabs:(fun _ -> !tabs)
    ~interrupt:(fun id -> interrupted := id :: !interrupted);
  let session = Session.create "ses_parent" in
  let state = L.create ~options session in
  (* submitting: a turn in flight shows the animated spinner,
     esc stop, the pending queue and the running subagent count *)
  let state, action = L.submit_text state "hello" in
  assert (action = L.Submit "hello");
  assert (L.is_running state);
  let state, action =
    L.submit_text state ~delivery:S.Queue "later please"
  in
  assert (action = L.Queued S.Queue);
  assert (L.pending_count state = 1);
  let state = L.tick state in
  let frame = render state in
  assert (contains frame "esc stop" || contains frame "esc interrupt");
  assert (contains frame "1 pending");
  assert (contains frame "1 subagent");
  assert (contains frame "ctrl+x q");
  (* footer_status carries pending + subagent counts *)
  let status = L.footer_status state in
  assert (contains status "running");
  assert (contains status "1 pending");
  assert (contains status "1 subagent");

  (* leader+q opens the pending menu the statusline advertises,
     and leader alone paints no invented notice *)
  let state, _ = L.step_key state Mini.Ctrl_x in
  assert (state.mini.Mini.notice = "");
  let state, _ = L.step_key state (Mini.Char "q") in
  assert (contains (render state) "Pending prompts");
  assert (contains (render state) "later please");
  let state, _ = L.step_key state Mini.Escape in
  assert (not (contains (render state) "Pending prompts"));

  (* down (session.child.first) opens the subagent picker with
     only active tabs; tab toggles to inactive *)
  let state, _ = L.step_key state Mini.Down in
  let frame = render state in
  assert (contains frame "Select subagent");
  assert (contains frame "Inspect auth flow");
  assert (not (contains frame "Write migration plan"));
  assert (contains frame "tab show inactive");
  let state, _ = L.step_key state Mini.Tab in
  let frame = render state in
  assert (contains frame "Write migration plan");
  assert (contains frame "done");
  assert (contains frame "tab show active");
  let state, _ = L.step_key state Mini.Tab in
  assert (contains (render state) "Inspect auth flow");
  (* up from the first item closes back to the composer *)
  let state, _ = L.step_key state Mini.Up in
  assert (not (contains (render state) "Select subagent"));

  (* enter opens the inspector: header, detail, count, hints *)
  let state, _ = L.step_key state Mini.Down in
  let state, _ = L.step_key state Mini.Enter in
  let frame = render state in
  assert (contains frame "Inspect auth flow");
  assert (contains frame "Explore");
  assert (contains frame "inspect the auth flow");
  assert (contains frame "found the token check");
  assert (contains frame "ctrl+d interrupt");
  assert (contains frame "1 of 2");
  assert (L.footer_cursor ~width:160 ~height:45 state = None);
  (* composer keys do not leak through the inspector *)
  let state, _ = L.step_key state (Mini.Char "x") in
  assert (state.mini.Mini.input = "");
  (* ctrl+d interrupts the running child *)
  let state, action = L.step_key state Mini.Ctrl_d in
  assert (action = L.Subagent_interrupt "ses_a");
  assert (!interrupted = [ "ses_a" ]);
  (* tab cycles to the next tab, wrapping; a settled tab shows
     its status icon and no interrupt hint *)
  let state, _ = L.step_key state Mini.Tab in
  let frame = render state in
  assert (contains frame "Write migration plan");
  assert (contains frame "migration plan draft");
  assert (contains frame "2 of 2");
  assert (not (contains frame "ctrl+d interrupt"));
  assert (contains frame "\u{25cf}");
  let state, action = L.step_key state Mini.Ctrl_d in
  assert (action = L.Continue);
  assert (!interrupted = [ "ses_a" ]);
  let state, _ = L.step_key state Mini.Tab in
  assert (contains (render state) "1 of 2");
  (* esc returns to the composer *)
  let state, _ = L.step_key state Mini.Escape in
  assert (not (contains (render state) "ctrl+d interrupt"));
  assert (contains (render state) "esc stop" || contains (render state) "esc interrupt");

  (* command palette carries the View subagents row *)
  let state, _ = L.step_key state Mini.Ctrl_p in
  let frame = render state in
  assert (contains frame "View subagents");
  assert (contains frame "1 active");
  let state, _ = L.step_key state Mini.Escape in

  (* a vanished tab closes its inspector (route effect) *)
  let state, _ = L.step_key state Mini.Down in
  let state, _ = L.step_key state Mini.Enter in
  assert (contains (render state) "ctrl+d interrupt");
  tabs := [ (done_tab, [ entry Mini.Assistant "migration plan draft" ]) ];
  let state = L.tick state in
  assert (not (contains (render state) "ctrl+d interrupt"));
  (* empty detail reads as the original's placeholder *)
  tabs := [ (running, []) ];
  let state, _ = L.step_key state Mini.Down in
  let state, _ = L.step_key state Mini.Enter in
  assert (contains (render state) "No subagent activity yet");
  let state, _ = L.step_key state Mini.Escape in
  ignore state;

  (* no tabs: down keeps its history/composer meaning *)
  tabs := [];
  let state = L.create ~options (Session.create "ses_solo") in
  let state, _ = L.step_key state Mini.Down in
  assert (not (contains (render state) "Select subagent"));
  (* leader+q with nothing pending types the q *)
  let state, _ = L.step_key state Mini.Ctrl_x in
  let state, _ = L.step_key state (Mini.Char "q") in
  assert (state.mini.Mini.input = "q");
  L.set_subagent_hooks ~tabs:(fun _ -> []) ~interrupt:(fun _ -> ());
  print_endline "test_par722 ok"

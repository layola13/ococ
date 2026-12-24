(* par216: TUI batch -- session.view acknowledgement + tab
   unread, tab scroll anchor (part/group+screenY, par226), mini footer
   program-status, compaction in-place-complete re-anchor,
   Find shown-text counting. Original: context/session-tabs.tsx
   (isUnread/status/ack effect/scrollAnchors),
   routes/session/index.tsx (saveScrollAnchor/
   restoreScrollPosition, fold effect), mini/footer.ts
   (sessions callback), routes/session/find.ts findMatches
   shown + find-view.tsx paintChunks. *)

open Ocaml_opencode_lib

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let strip_ansi text =
  let buffer = Buffer.create (String.length text) in
  let rec go i =
    if i < String.length text then
      if text.[i] = '\027' then
        let rec skip j =
          if j < String.length text
             && not (text.[j] >= '@' && text.[j] <= '~')
          then skip (j + 1)
          else j + 1
        in
        go (skip (i + 2))
      else begin
        Buffer.add_char buffer text.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buffer

let model : Message.model_ref =
  { providerID = "anthropic"; id = "claude-opus-4-1"; variant = None }

let compaction_completed id summary =
  Message.Compaction
    {
      base = Message.base ~id ();
      reason = "auto";
      status =
        Message.Compaction_completed
          {
            model = None;
            credentialID = None;
            native_messages = None;
            native_extra = [];
            summary;
            cost = None;
            tokens = None;
          };
    }

let compaction_running id summary =
  Message.Compaction
    {
      base = Message.base ~id ();
      reason = "auto";
      status = Message.Compaction_running { summary };
    }

let filler i =
  Message.assistant
    ~id:(Printf.sprintf "msg_f%d" i)
    ~agent:"build" ~model
    [
      Message.Text
        {
          text =
            Printf.sprintf "filler %d line one\nfiller %d line two" i i;
          native = None;
        };
    ]

let make_state ?(width = 100) ?(height = 30) messages =
  let session = Session.create_new ~title:"Par216" () in
  List.iter (fun m -> ignore (Session.add_message session m)) messages;
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let state = Tui_app.create ~width ~height tui in
  let screens =
    {
      state.screens with
      experiments_config =
        [ ("session-find", true); ("compaction_fold", true) ];
      experiments_flag_enabled =
        (fun name -> name = "session-find" || name = "compaction_fold");
      session_verbosity = "medium";
    }
  in
  let state = Tui_app.set_screens state screens in
  let app = state.live.app in
  {
    state with
    live =
      {
        state.live with
        app =
          {
            app with
            tui = { app.tui with Tui.session_verbosity = "medium" };
          };
      };
  }

let start_of state id =
  Option.get
    (List.find_map
       (fun (mid, start, _) -> if mid = id then Some start else None)
       (Tui_app.message_row_starts_of state))

let offset_of state =
  let _, _, _, offset = Tui_app.transcript_geometry state in
  offset

let () =
  (* --- session.view ack state machine --- *)
  let due state ~now ~focused ~idle ~viewed =
    Session_view.ack_due state ~now ~focused ~session_id:"ses_1" ~idle
      ~viewed
  in
  (* unfocused / no idle / already read: no post *)
  let _, post =
    due Session_view.ack_empty ~now:0. ~focused:false ~idle:(Some 10L)
      ~viewed:None
  in
  assert (post = None);
  let _, post =
    due Session_view.ack_empty ~now:0. ~focused:true ~idle:None
      ~viewed:None
  in
  assert (post = None);
  let _, post =
    due Session_view.ack_empty ~now:0. ~focused:true ~idle:(Some 10L)
      ~viewed:(Some 10L)
  in
  assert (post = None);
  (* unread + focused: post, watermark recorded before the
     request so a re-run does not re-post *)
  let state, post =
    due Session_view.ack_empty ~now:0. ~focused:true ~idle:(Some 10L)
      ~viewed:(Some 5L)
  in
  assert (post = Some 10L);
  let _, post = due state ~now:0. ~focused:true ~idle:(Some 10L) ~viewed:None in
  assert (post = None);
  (* a newer idle posts again *)
  let state, post =
    due state ~now:0. ~focused:true ~idle:(Some 20L) ~viewed:(Some 10L)
  in
  assert (post = Some 20L);
  (* failure forgets the watermark and backs off 250ms, 500ms,
     ... capped at 5s; the retry waits out the delay *)
  let state =
    Session_view.ack_failed state ~now:100. ~session_id:"ses_1" ~idle:20L
  in
  let _, post =
    due state ~now:100.1 ~focused:true ~idle:(Some 20L) ~viewed:None
  in
  assert (post = None);
  let state, post =
    due state ~now:100.25 ~focused:true ~idle:(Some 20L) ~viewed:None
  in
  assert (post = Some 20L);
  let state =
    Session_view.ack_failed state ~now:200. ~session_id:"ses_1" ~idle:20L
  in
  assert (state.retry_at = 200.5);
  assert (Session_view.view_retry_delay 10 = 5.);
  (* stale failure (watermark moved on) is ignored *)
  let state2 =
    Session_view.ack_failed state ~now:300. ~session_id:"ses_1" ~idle:99L
  in
  assert (state2 = state);
  (* success resets attempts *)
  let state, _ =
    due state ~now:201. ~focused:true ~idle:(Some 20L) ~viewed:None
  in
  let state = Session_view.ack_succeeded state in
  assert (state.attempt = 0 && state.retry_at = 0.);

  (* --- unread kind --- *)
  assert (
    Session_view.unread_kind ~idle:(Some 10L) ~viewed:None
      ~outcome:(Some "failed")
    = Some `Error);
  assert (
    Session_view.unread_kind ~idle:(Some 10L) ~viewed:(Some 5L)
      ~outcome:(Some "succeeded")
    = Some `Activity);
  assert (
    Session_view.unread_kind ~idle:(Some 10L) ~viewed:(Some 10L)
      ~outcome:(Some "failed")
    = None);
  assert (
    Session_view.unread_kind ~idle:None ~viewed:None ~outcome:None = None);

  (* --- tab unread wiring (tabs_with_status) --- *)
  let state = make_state [ Message.user ~id:"msg_u" "hello" ] in
  let current = (Tui_app.tui state).Tui.session in
  current.time_idle <- Some 100L;
  current.time_viewed <- Some 50L;
  current.outcome <- Some "failed";
  let entry id idle viewed outcome =
    Tui_dialog.make_session_entry ~id ~title:id ?idle_ms:idle
      ?viewed_ms:viewed ?outcome ()
  in
  let state =
    {
      state with
      sessions =
        [
          entry "ses_bg" (Some 100L) None (Some "succeeded");
          entry "ses_read" (Some 100L) (Some 100L) (Some "failed");
          entry "ses_err" (Some 100L) (Some 1L) (Some "failed");
        ];
      tabs =
        Tui_sidebar.create_tabs
          [
            Tui_sidebar.make_tab current.id;
            Tui_sidebar.make_tab "ses_bg";
            Tui_sidebar.make_tab "ses_read";
            Tui_sidebar.make_tab "ses_err";
            Tui_sidebar.make_tab "ses_unknown";
          ]
          current.id;
    }
  in
  let tabs = (Tui_app.tabs_with_status state state.tabs).tabs in
  let unread_of id =
    (List.find (fun (t : Tui_sidebar.tab) -> t.session_id = id) tabs)
      .unread
  in
  assert (unread_of current.id = Some Tui_sidebar.Error_unread);
  assert (unread_of "ses_bg" = Some Tui_sidebar.Activity);
  assert (unread_of "ses_read" = None);
  assert (unread_of "ses_err" = Some Tui_sidebar.Error_unread);
  assert (unread_of "ses_unknown" = None);
  (* the ack clears the viewed tab's badge in place *)
  Session_view.apply_view current ~idle:100L;
  let tabs = (Tui_app.tabs_with_status state state.tabs).tabs in
  assert (
    (List.find
       (fun (t : Tui_sidebar.tab) -> t.session_id = current.id)
       tabs)
      .unread
    = None);

  (* --- mark_session_viewed persists row-only, never regresses --- *)
  let get_ok = function
    | Ok value -> value
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let db = get_ok (Sqlite_store.open_store ":memory:") in
  let location =
    {
      Sqlite_store.project_id = "proj_test";
      directory = "/tmp/project";
      slug = "test-slug";
      version = "2.6.6";
      workspace_id = None;
      path = None;
    }
  in
  ignore
    (get_ok
       (Sqlite_store.upsert_project db ~id:"proj_test"
          ~worktree:"/tmp/project" ()));
  let stored = Session.create_new ~title:"Stored" () in
  ignore (Session.add_message stored (Message.user "keep me"));
  stored.time_idle <- Some 100L;
  ignore (get_ok (Sqlite_store.save_session db ~location stored));
  ignore
    (get_ok (Sqlite_store.mark_session_viewed db stored.id ~viewed:100L));
  ignore
    (get_ok (Sqlite_store.mark_session_viewed db stored.id ~viewed:50L));
  let rows =
    get_ok
      (Sqlite_store.exec db
         (Printf.sprintf
            "SELECT time_viewed FROM session_v2 WHERE id = '%s';"
            stored.id))
  in
  assert (rows = [ "100" ]);
  (* history untouched by the row-only update *)
  let messages =
    get_ok
      (Sqlite_store.exec db
         (Printf.sprintf
            "SELECT count(*) FROM session_message WHERE session_id = \
             '%s';"
            stored.id))
  in
  assert (messages = [ "1" ]);

  (* --- tab scroll anchor: message+screenY --- *)
  let messages = List.init 40 filler in
  let state = make_state messages in
  (* following the bottom saves no anchor *)
  assert (Tui_app.save_scroll_anchor state = None);
  let anchor_start = start_of state "msg_f20" in
  (* reader at msg_f20's part row: screen row 0 (the next part
     sits below its gap row at screen row 2, past the inset) *)
  let state = Tui_app.set_offset state (anchor_start + 1) in
  let anchor = Option.get (Tui_app.save_scroll_anchor state) in
  assert (
    anchor.anchor_target
    = Tui_message.Anchor_part { message_id = "msg_f20"; part_id = "text:0" });
  assert (anchor.anchor_screen_y = 0);
  (* restore at a different width: the message lands back on
     its screen row even though absolute rows moved *)
  let narrow = make_state ~width:50 messages in
  let narrow = Tui_app.restore_scroll_anchor narrow (Some anchor) in
  assert (start_of narrow "msg_f20" + 1 - offset_of narrow = 0);
  (* vanished anchor follows the bottom *)
  let gone =
    Tui_app.restore_scroll_anchor narrow
      (Some
         {
           Tui_app.anchor_target =
             Tui_message.Anchor_part
               { message_id = "msg_gone"; part_id = "text:0" };
           anchor_screen_y = 0;
           anchor_slack = false;
         })
  in
  assert (gone.transcript_offset = None);
  (* switch away and back restores by anchor; closing the tab
     drops it *)
  let home_session = (Tui_app.tui state).Tui.session in
  let other = Session.create_new ~title:"Other" () in
  ignore (Session.add_message other (Message.user "elsewhere"));
  let state = Tui_app.switch_session state other in
  (* history grows while away; the anchor still lands the
     message on its screen row *)
  List.iter
    (fun m -> ignore (Session.add_message home_session m))
    (List.init 5 (fun i -> filler (200 + i)));
  let state = Tui_app.switch_session state home_session in
  assert (offset_of state = anchor_start + 1);
  let state = Tui_app.forget_tab_scroll state "ses_x" in
  assert (not (List.mem_assoc "ses_x" state.tab_scroll));
  (* anchor inside a since-folded summary goes to its divider *)
  let messages =
    List.init 12 filler
    @ [ compaction_completed "msg_c" "alpha\nbeta\ngamma\ndelta" ]
    @ List.init 12 (fun i -> filler (100 + i))
  in
  let state = make_state messages in
  let header = start_of state "msg_c" in
  let state =
    Tui_app.restore_scroll_anchor state
      (Some
         {
           Tui_app.anchor_target =
             Tui_message.Anchor_part
               { message_id = "msg_c"; part_id = "message" };
           anchor_screen_y = -4;
           anchor_slack = false;
         })
  in
  assert (offset_of state = header + 1);

  (* --- compaction completes in place and folds: re-anchor --- *)
  let summary = "alpha\nbeta\ngamma\ndelta\nepsilon\nzeta" in
  let messages =
    List.init 12 filler
    @ [ compaction_running "msg_c" summary ]
    @ List.init 30 (fun i -> filler (100 + i))
  in
  (* par700: while running the compaction row is pending at
     the tail, so the summary must outgrow the viewport for a
     reader inside it to be away from the bottom *)
  let tall_summary =
    List.init 40 (fun i -> Printf.sprintf "summary line %d" i)
    |> String.concat "\n\n"
  in
  let tall_messages =
    List.init 12 filler
    @ [ compaction_running "msg_c" tall_summary ]
    @ List.init 30 (fun i -> filler (100 + i))
  in
  let state = make_state tall_messages in
  let session = (Tui_app.tui state).Tui.session in
  (* baseline recorded by ticks while the turn ran *)
  let state = { state with running_compactions = [ "msg_c" ] } in
  (* reader inside the streaming summary, away from bottom *)
  let header = start_of state "msg_c" in
  let state = Tui_app.set_offset state (header + 4) in
  (* completion lands in place (same session object) *)
  ignore
    (Session.replace_message session
       (compaction_completed "msg_c" tall_summary));
  let state = Tui_app.tick state in
  assert (state.running_compactions = []);
  (* folded under the reader: offset lands on the divider.
     Corrected by par700: while running, rows.ts holds the
     compaction pending after the fillers, so [header] is its
     tail position; completion settles it back into history
     position and the divider there is the landing row. *)
  ignore header;
  assert (offset_of state = start_of state "msg_c" + 1);
  (* reader below a completing compaction keeps their place *)
  let state = make_state messages in
  let session = (Tui_app.tui state).Tui.session in
  let state = { state with running_compactions = [ "msg_c" ] } in
  let below_start = start_of state "msg_f105" in
  let state = Tui_app.set_offset state (below_start + 1 - 2) in
  ignore
    (Session.replace_message session
       (compaction_completed "msg_c" summary));
  let state = Tui_app.tick state in
  assert (start_of state "msg_f105" + 1 - offset_of state = 2);
  (* following the bottom stays there *)
  let state = make_state messages in
  let session = (Tui_app.tui state).Tui.session in
  let state = { state with running_compactions = [ "msg_c" ] } in
  ignore
    (Session.replace_message session
       (compaction_completed "msg_c" summary));
  let state = Tui_app.tick state in
  assert (state.transcript_offset = None);

  (* --- Find shown counting --- *)
  let shown (part : Tui_find.part) =
    if not part.markdown then None
    else
      Tui_message.find_shown_count part.text
        (Tui_find.pattern "needle")
  in
  let history =
    [
      Message.user ~id:"msg_u" "needle in prompt";
      Message.assistant ~id:"msg_a" ~agent:"build" ~model
        [
          Message.Text
            {
              text =
                "```needle\ncode needle\n```\n\
                 [label](https://example.com/needle) and **nee**dle\n\
                 plain needle";
              native = None;
            };
        ];
    ]
  in
  (* source count: prompt 1 + fence info 1 + code 1 + link
     target 1 + split 0 + plain 1 = 5 *)
  assert (List.length (Tui_find.matches history "needle") = 5);
  (* shown count: fence info concealed, the split **nee**dle
     joins (our renderer shows link targets, so that one still
     counts): prompt 1 + code 1 + url 1 + joined 1 + plain 1 *)
  let matches = Tui_find.matches ~shown history "needle" in
  assert (List.length matches = 5);
  assert (Tui_find.counts matches = [ ("msg_u", 1); ("msg_a", 4) ]);
  (* fence info alone: source counts it, shown does not *)
  let fence_only =
    [
      Message.assistant ~id:"msg_f" ~agent:"build" ~model
        [ Message.Text { text = "```needle\ncode\n```"; native = None } ];
    ]
  in
  assert (List.length (Tui_find.matches fence_only "needle") = 1);
  assert (Tui_find.matches ~shown fence_only "needle" = []);
  (* source mode shows the source: no shown count *)
  assert (
    Tui_message.find_shown_count ~mode:Tui_message.Source "```needle\nx"
      (Tui_find.pattern "needle")
    = None);
  (* paint: the joined match paints as one occurrence, current
     stronger, plain text intact *)
  let message =
    Message.assistant ~id:"msg_p" ~agent:"build" ~model
      [ Message.Text { text = "a **nee**dle here"; native = None } ]
  in
  let find =
    {
      Tui_message.fv_query = "needle";
      fv_current = Some ("msg_p", "text:0", 0);
      fv_found = None;
      fv_counts = [ ("msg_p", 1) ];
    }
  in
  let lines =
    Tui_message.message_lines ~color:true ~width:80
      ~verbosity:Tui_message.Medium ~find message
  in
  let joined = String.concat "\n" lines in
  assert (contains (strip_ansi joined) "a needle here");
  (* find background SGR present (painted, not plain) *)
  assert (contains joined "\027[");
  assert (strip_ansi joined <> joined);
  (* app level: a query matching only concealed markup finds
     nothing *)
  let state =
    make_state
      [
        Message.assistant ~id:"msg_a" ~agent:"build" ~model
          [
            Message.Text
              {
                text = "```needle\ncode\n```";
                native = None;
              };
          ];
      ]
  in
  let state, _ = Tui_app.dispatch_command state "session.find" in
  let state =
    String.fold_left
      (fun state c ->
        fst (Tui_app.step_term_event state (`Key (`ASCII c, []))))
      state "needle"
  in
  let rendered =
    String.concat "\n"
      (Tui_app.render_lines ~color:false ~width:100 ~height:30 state)
  in
  assert (contains rendered "Find \u{00b7} No matches");

  (* --- mini program-status selection --- *)
  let pending view running queued subagent =
    Tui_program_status.mini_pending ~session_id:"ses_mini" ~title:None
      ~view ~running ~queued ~subagent_running:subagent
  in
  assert (pending `Prompt false 0 false = []);
  (match pending `Permission false 0 false with
   | [ p ] ->
       assert (
         p.pending_state
         = Tui_program_status.Blocked
             (Tui_program_status.Permission, Some "Permission needs input"))
   | _ -> assert false);
  (match pending `Form true 3 true with
   | [ p ] ->
       assert (
         p.pending_state
         = Tui_program_status.Blocked
             (Tui_program_status.Question, Some "Input needs response"))
   | _ -> assert false);
  (match pending `Prompt false 1 false with
   | [ p ] -> assert (p.pending_state = Tui_program_status.Working)
   | _ -> assert false);
  (match pending `Prompt false 0 true with
   | [ p ] -> assert (p.pending_state = Tui_program_status.Working)
   | _ -> assert false);
  (* wire form: root blocked record + per-session record *)
  let records = ref [] in
  let sent =
    Tui_program_status.sync ~sent:[]
      (pending `Form false 0 false)
      (fun record ->
        records := Tui_program_status.encode record :: !records;
        true)
  in
  let records = List.rev !records in
  assert (
    List.exists
      (fun r -> contains r "state=blocked:kind=question:app=opencode")
      records);
  assert (
    List.exists
      (fun r -> contains r "state=blocked:id=ses_mini:kind=question")
      records);
  (* idle again: per-session clear, root idle *)
  let records = ref [] in
  let _sent =
    Tui_program_status.sync ~sent (pending `Prompt false 0 false)
      (fun record ->
        records := Tui_program_status.encode record :: !records;
        true)
  in
  let records = List.rev !records in
  assert (List.exists (fun r -> contains r "state=clear:id=ses_mini") records);
  assert (List.exists (fun r -> contains r "state=idle") records);
  print_endline "test_par216 ok"

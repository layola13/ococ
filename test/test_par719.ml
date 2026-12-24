(* par719: ses_ session mention vs opencode v2.6.6
   util/session-mention.ts (+ its unit test),
   util/session-title-fallback.ts displayLabel and
   tui/src/ui/session-link.ts linkSpans (source read as text
   only, never compiled or run).

   Gap: ococ had parseSessionID for lookup inputs
   (tui_dialog/tui_screens) but no sessionMentions scan and no
   markdown session-link split, so a ses_ id in prose never
   became a titled, clickable link. Leg 1 lands the pure scan /
   parse / label / segment split; leg 2 wires it into the
   markdown renderer (inline hook filter ses_, markup.link.url
   + underline, table/link/code/fence exclusions, label-change
   re-render scoped to mentioning chunks, deduped sync queue,
   plain-click target resolution clearing dialogs). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par719: " ^ name)

let id = "ses_0123456789abcdefghijklmnop"

let ids text = List.map (fun m -> m.Session_mention.id) (Session_mention.mentions text)

let () =
  (* original unit test: round-trip independently of the title *)
  check "serialize" (Session_mention.serialize id = "@session:" ^ id);
  check "parse mention"
    (Session_mention.parse_mention ("@session:" ^ id) = Some id);
  check "parse raw" (Session_mention.parse_mention id = Some id);
  check "scan two"
    (ids ("See @session:" ^ id ^ ", then " ^ id ^ ".") = [ id; id ]);
  (* original unit test: malformed or embedded IDs *)
  List.iter
    (fun text ->
      check ("no parse " ^ text) (Session_mention.parse_mention text = None);
      check ("no scan " ^ text) (Session_mention.mentions text = []))
    [
      "ses_123";
      "@session:" ^ id ^ "extra";
      "x" ^ id;
      id ^ "/path";
      "https://host/" ^ id;
      "@other:" ^ id;
      id ^ "_x";
    ];
  (* boundary lookarounds: [\w/:@-] before, [\w/-] after *)
  List.iter
    (fun text -> check ("blocked " ^ text) (ids text = []))
    [
      "_" ^ id; "-" ^ id; ":" ^ id; "@" ^ id; "/" ^ id;
      id ^ "-x"; "a @session:" ^ id ^ "b";
    ];
  check "paren ok" (ids ("(" ^ id ^ ")") = [ id ]);
  check "dot ok" (ids (id ^ ".") = [ id ]);
  check "offsets"
    (match Session_mention.mentions ("See @session:" ^ id ^ ", then " ^ id ^ ".") with
     | [ a; b ] ->
         a.start = 4 && a.end_ = 4 + 39 && a.text = "@session:" ^ id
         && b.start = 4 + 39 + 7 && b.end_ = b.start + 30 && b.text = id
     | _ -> false);
  (* parseSessionID *)
  check "id raw" (Session_mention.parse_session_id id = Some id);
  check "id padded"
    (Session_mention.parse_session_id ("  " ^ id ^ "  ") = Some id);
  check "id mention"
    (Session_mention.parse_session_id ("@session:" ^ id) = Some id);
  check "id long raw"
    (Session_mention.parse_session_id "ses_12345678901234567"
     = Some "ses_12345678901234567");
  check "id short" (Session_mention.parse_session_id "ses_short" = None);
  check "id spaces"
    (Session_mention.parse_session_id "ses_with spaces in the middle" = None);
  check "id hello" (Session_mention.parse_session_id "hello" = None);
  check "id empty" (Session_mention.parse_session_id "   " = None);
  (* displayLabel *)
  check "label none root"
    (Session_mention.display_label ~title:None ~parent_id:false
     = "New session");
  check "label none child"
    (Session_mention.display_label ~title:None ~parent_id:true
     = "Child session");
  check "label collapse new"
    (Session_mention.display_label
       ~title:(Some "New session - 2026-12-24T01:02:03.456Z")
       ~parent_id:false
     = "New session");
  check "label collapse child"
    (Session_mention.display_label
       ~title:(Some "Child session - 2026-12-24T01:02:03.456Z")
       ~parent_id:true
     = "Child session");
  check "label keep title"
    (Session_mention.display_label ~title:(Some "Fix the bug")
       ~parent_id:false
     = "Fix the bug");
  check "label near miss kept"
    (Session_mention.display_label
       ~title:(Some "New session - 2026-12-24") ~parent_id:false
     = "New session - 2026-12-24");
  (* linkSpans split *)
  let label_of target = if target = id then Some "Fix the bug" else None in
  let segments ?(conceal = true) ?(table_cell = false) ?(is_link = false)
      ?(is_code = false) text =
    Session_mention.link_segments ~conceal ~table_cell ~is_link ~is_code
      ~label_of text
  in
  check "link conceal"
    (segments ("See " ^ id ^ " now")
     = [
         Session_mention.Plain "See ";
         Session_mention.Link { text = "@Fix the bug"; target = id };
         Session_mention.Plain " now";
       ]);
  check "link raw mode shows source"
    (segments ~conceal:false ("@session:" ^ id)
     = [ Session_mention.Link { text = "@session:" ^ id; target = id } ]);
  check "table cell plain"
    (segments ~table_cell:true id = [ Session_mention.Plain id ]);
  check "existing link plain"
    (segments ~is_link:true id = [ Session_mention.Plain id ]);
  check "code exact links"
    (segments ~is_code:true ("`" ^ id ^ "`")
     = [
         Session_mention.Plain "`";
         Session_mention.Link { text = "@Fix the bug"; target = id };
         Session_mention.Plain "`";
       ]);
  check "code command stays copyable"
    (segments ~is_code:true ("`opencode --session " ^ id ^ "`")
     = [ Session_mention.Plain ("`opencode --session " ^ id ^ "`") ]);
  check "unlabelled stays plain"
    (Session_mention.link_segments ~conceal:true ~table_cell:false
       ~is_link:false ~is_code:false ~label_of:(fun _ -> None) id
     = [ Session_mention.Plain id ]);
  check "no mention plain" (segments "hello" = [ Session_mention.Plain "hello" ]);

  (* --- leg 2: renderer wiring --- *)
  let contains haystack needle =
    let h = String.length haystack and n = String.length needle in
    let rec go i =
      i + n <= h && (String.sub haystack i n = needle || go (i + 1))
    in
    n = 0 || go 0
  in
  let md ?(mode = Tui_message.Rendered) ?(color = false) text =
    Tui_message.markdown_lines ~color ~mode ~session_label:label_of
      ~width:80 text
    |> String.concat "\n"
  in
  check "prose mention renders @label"
    (md ("See " ^ id ^ " now") = "See @Fix the bug now");
  check "mention form renders @label"
    (md ("See @session:" ^ id ^ " now") = "See @Fix the bug now");
  check "source mode shows raw mention as link text"
    (md ~mode:Tui_message.Source ("See " ^ id ^ " now")
     = "See " ^ id ^ " now");
  check "heading mention links"
    (md ("# About " ^ id) = "About @Fix the bug");
  check "heading source keeps markers, mention raw"
    (md ~mode:Tui_message.Source ("# About " ^ id)
     = "# About " ^ id);
  check "emphasis mention links"
    (md ("**" ^ id ^ "**") = "@Fix the bug");
  check "emphasis source mention raw inside markers"
    (md ~mode:Tui_message.Source ("**" ^ id ^ "**")
     = "**" ^ id ^ "**");
  check "list mention links"
    (contains (md ("- see " ^ id)) "@Fix the bug");
  check "quote mention links"
    (contains (md ("> see " ^ id)) "@Fix the bug");
  (* table cells return spans unchanged *)
  let table =
    md ("| A |\n| --- |\n| " ^ id ^ " |")
  in
  check "table cell stays plain id"
    (contains table id && not (contains table "@Fix the bug"));
  (* an existing link span stays a link, label not rewritten *)
  let linked = md ("[" ^ id ^ "](https://example.com)") in
  check "link span unchanged"
    (contains linked id && not (contains linked "@Fix the bug"));
  check "code span exact links"
    (md ("`" ^ id ^ "`") = "`@Fix the bug`");
  check "code command stays copyable"
    (md ("`opencode --session " ^ id ^ "`")
     = "opencode --session " ^ id);
  check "fenced code never links"
    (let fenced = md ("```\n" ^ id ^ "\n```") in
     contains fenced id && not (contains fenced "@Fix the bug"));
  check "unlabelled mention stays plain"
    (Tui_message.markdown_lines ~color:false
       ~session_label:(fun _ -> None) ~width:80 ("See " ^ id)
     = [ "See " ^ id ]);
  check "no resolver stays plain"
    (Tui_message.markdown_lines ~color:false ~width:80 ("See " ^ id)
     = [ "See " ^ id ]);
  (* markup.link.url fg + underline on the link segment *)
  let link_color = Tui_theme.default.Tui_theme.markdown.link in
  let colored = md ~color:true ("See " ^ id ^ " now") in
  check "link segment underlined with link fg"
    (contains colored
       (Printf.sprintf "\027[4;38;2;%d;%d;%dm@Fix the bug"
          link_color.Tui_theme.r link_color.g link_color.b));
  (* label change re-renders only through the chunk cache key:
     plain while unknown, @label once it lands, new title after *)
  let model : Message.model_ref =
    { providerID = "prov719"; id = "mod719"; variant = None }
  in
  let message =
    Message.assistant ~id:"msg_par719" ~agent:"build" ~model
      ~time_created:1000L ~time_completed:3000L ~finish:"stop"
      [ Message.Text { text = "See " ^ id ^ " now"; native = None } ]
  in
  let label = ref None in
  let render () =
    Tui_message.render_messages ~color:false ~width:80
      ~session_label:(fun target ->
        if target = id then !label else None)
      [ message ]
    |> String.concat "\n"
  in
  check "unknown label renders plain id" (contains (render ()) id);
  label := Some "Fix the bug";
  check "landed label re-renders @label"
    (contains (render ()) "@Fix the bug");
  let miss = !Tui_message.dbg_miss in
  ignore (render ());
  check "same label cache-hits" (!Tui_message.dbg_miss = miss);
  label := Some "Renamed session";
  check "changed label re-renders"
    (contains (render ()) "@Renamed session");
  (* click target resolution, wrapped link on both row segments *)
  let wrapped =
    Message.assistant ~id:"msg_par719_wrap" ~agent:"build" ~model
      ~time_created:1000L ~time_completed:3000L ~finish:"stop"
      [
        Message.Text
          { text = "See " ^ id ^ " now please"; native = None };
      ]
  in
  let at ~row ~col =
    Tui_message.session_link_at ~width:16 ~message_id:"msg_par719_wrap"
      ~row ~col ~session_label:label_of [ wrapped ]
  in
  let plain_lines =
    Tui_message.message_lines ~color:false ~width:16
      ~session_label:label_of wrapped
  in
  check "wrapped label splits rows"
    (List.length plain_lines >= 2
     && contains (List.nth plain_lines 0) "@Fix"
     && contains (List.nth plain_lines 1) "bug");
  check "click on first segment resolves" (at ~row:0 ~col:7 = Some id);
  check "click on wrapped segment resolves" (at ~row:1 ~col:4 = Some id);
  check "click off link resolves nothing" (at ~row:0 ~col:3 = None);
  check "click past link resolves nothing" (at ~row:1 ~col:10 = None);
  (* labelOf: current/archived plain, unknown queues one sync,
     missing never re-queues, known paints displayLabel *)
  let current_id = "ses_current0000000000000000aa" in
  let archived_id = "ses_archived0000000000000000a" in
  let known_id = id in
  let session =
    Session.create
      ~location:{ Session.directory = "/tmp"; workspaceID = None }
      current_id
  in
  let tui =
    Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp"
      ~color_enabled:false session
  in
  let entry ~id ~title ?(archived = false) () =
    Tui_dialog.make_session_entry ~id ~title ~archived ()
  in
  let state =
    Tui_app.create ~width:80 ~height:24
      ~sessions:
        [
          entry ~id:current_id ~title:"Current" ();
          entry ~id:archived_id ~title:"Old" ~archived:true ();
          entry ~id:known_id ~title:"Fix the bug" ();
        ]
      tui
  in
  let label_of_state = Tui_app.session_link_label_of state in
  check "current session plain" (label_of_state current_id = None);
  check "archived session plain" (label_of_state archived_id = None);
  check "known session labelled"
    (label_of_state known_id = Some "Fix the bug");
  let unknown_id = "ses_unknown00000000000000000a" in
  check "unknown plain for now" (label_of_state unknown_id = None);
  check "unknown queued once"
    (!(state.Tui_app.session_link_queue) = [ unknown_id ]);
  ignore (label_of_state unknown_id);
  check "unknown not re-queued"
    (!(state.Tui_app.session_link_queue) = [ unknown_id ]);
  let state =
    Tui_app.apply_session_link_sync
      { state with Tui_app.session_link_inflight = [ unknown_id ] }
      [ (unknown_id, None) ]
  in
  state.Tui_app.session_link_queue := [];
  check "missing stays plain"
    (Tui_app.session_link_label_of state unknown_id = None);
  check "missing never re-queues"
    (!(state.Tui_app.session_link_queue) = []);
  let state =
    Tui_app.apply_session_link_sync state
      [ (unknown_id, Some (entry ~id:unknown_id ~title:"Landed" ())) ]
  in
  check "synced session labelled"
    (Tui_app.session_link_label_of state unknown_id = Some "Landed");
  (* onMouseUp decision: plain click clears dialogs + navigates *)
  check "plain click navigates clearing dialogs"
    (Tui_app.session_link_click ~plain_click:true ~dialog_open:true
       (Some id)
     = Some (true, id));
  check "plain click without dialog navigates"
    (Tui_app.session_link_click ~plain_click:true ~dialog_open:false
       (Some id)
     = Some (false, id));
  check "non-plain click does nothing"
    (Tui_app.session_link_click ~plain_click:false ~dialog_open:true
       (Some id)
     = None);
  check "click off link does nothing"
    (Tui_app.session_link_click ~plain_click:true ~dialog_open:true None
     = None);
  print_endline "par719 ok"

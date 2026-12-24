(* par719: ses_ session mention vs opencode v2.6.6
   util/session-mention.ts (+ its unit test),
   util/session-title-fallback.ts displayLabel and
   tui/src/ui/session-link.ts linkSpans (source read as text
   only, never compiled or run).

   Gap: ococ had parseSessionID for lookup inputs
   (tui_dialog/tui_screens) but no sessionMentions scan and no
   markdown session-link split, so a ses_ id in prose never
   became a titled, clickable link. Leg 1 lands the pure scan /
   parse / label / segment split; wiring into the markdown
   renderer (inline hook filter ses_, markup.link.url +
   underline, plain-click navigate clearing dialogs, label
   change re-render) is the next leg. *)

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
  print_endline "par719 ok"

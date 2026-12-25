(* btw session links: feature-plugins/prompt/btw.tsx Answer
   dialog renders <markdown conceal ref={useSessionLinks()}>
   (ui/session-link.ts), so a known ses_ mention in the answer
   paints @displayLabel and a plain click clears the dialog
   stack and navigates; current/archived/missing stay plain
   IDs, table cells / existing links / code commands / fenced
   code never link, a code span links only when it is exactly
   a session ID. The scrollbox total is the padded rendered
   markdown height (rows + top/bottom fills). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("btwlinks: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let strip_ansi s =
  let buf = Buffer.create (String.length s) in
  let n = String.length s in
  let rec go i =
    if i < n then
      if s.[i] = '\027' && i + 1 < n && s.[i + 1] = '[' then begin
        let j = ref (i + 2) in
        while !j < n && not (s.[!j] >= '@' && s.[!j] <= '~') do
          incr j
        done;
        go (min n (!j + 1))
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

let known_id = "ses_0123456789abcdefghijklmnop"
let current_id = "ses_current00000000000000000aa"
let archived_id = "ses_archived00000000000000000a"
let unknown_id = "ses_unknown000000000000000000a"

let make_state () =
  let session =
    Session.create
      ~location:{ Session.directory = "/tmp"; workspaceID = None }
      current_id
  in
  let tui =
    Tui.create ~model:"test-model" ~provider:"test" ~directory:"/tmp"
      ~color_enabled:false session
  in
  let entry ~id ~title ?(archived = false) () =
    Tui_dialog.make_session_entry ~id ~title ~archived ()
  in
  Tui_app.create ~width:100 ~height:30
    ~sessions:
      [
        entry ~id:current_id ~title:"Current" ();
        entry ~id:archived_id ~title:"Old" ~archived:true ();
        entry ~id:known_id ~title:"Fix the bug" ();
      ]
    tui

let theme = Tui_theme.default

let btw_text state answer =
  Tui_notty.render_to_string ~width:100 ~height:30
    (Tui_pixel.btw_image ~new_designs:true ~theme ~width:100 ~height:30
       ~session_label:(Tui_app.session_link_label_of state)
       ~copied:false ~question:"why?" ~answer ())

let answer_text state answer =
  Tui_pixel.btw_answer_lines ~theme ~width:100
    ~session_label:(Tui_app.session_link_label_of state) answer
  |> List.map strip_ansi |> String.concat "\n"

(* cell (x, y) of the first occurrence of [label] in rendered
   full-screen lines *)
let find_cell lines label =
  let rec go y = function
    | [] -> failwith ("btwlinks: label not rendered: " ^ label)
    | line :: rest ->
        let n = String.length line and m = String.length label in
        let rec search i =
          if i + m > n then None
          else if String.sub line i m = label then
            Some (Tui.text_width (String.sub line 0 i), y)
          else search (i + 1)
        in
        (match search 0 with Some cell -> cell | None -> go (y + 1) rest)
  in
  go 0 lines

let image_lines state =
  Tui_notty.render_to_string ~width:100 ~height:30
    (Tui_app.image_of_state state)
  |> String.split_on_char '\n'

let click state (x, y) =
  let state, _ =
    Tui_app.step_term_event state (`Mouse (`Press `Left, (x, y), []))
  in
  Tui_app.step_term_event state (`Mouse (`Release, (x, y), []))

let () =
  let state = make_state () in
  (* --- rendered answer: markdown conceal + @label --- *)
  let text = btw_text state ("See **" ^ known_id ^ "** now") in
  check "known mention renders @label" (contains text "@Fix the bug");
  check "known mention hides ses id" (not (contains text known_id));
  check "markdown markers concealed" (not (contains text "**"));
  check "bold text kept" (contains text "See @Fix the bug now");
  (* current / archived / unknown stay plain IDs *)
  List.iter
    (fun (name, id) ->
      let text = btw_text state ("See " ^ id ^ " now") in
      check (name ^ " stays plain id") (contains text id);
      check (name ^ " no @label") (not (contains text "@Fix the bug")))
    [
      ("current", current_id);
      ("archived", archived_id);
      ("unknown", unknown_id);
    ];
  check "unknown queued one sync"
    (!(state.Tui_app.session_link_queue) = [ unknown_id ]);
  (* exclusions, through the btw answer rows *)
  let table = answer_text state ("| A |\n| --- |\n| " ^ known_id ^ " |") in
  check "table cell stays plain"
    (contains table known_id && not (contains table "@Fix the bug"));
  let linked =
    answer_text state ("[" ^ known_id ^ "](https://example.com)")
  in
  check "existing link span unchanged"
    (contains linked known_id && not (contains linked "@Fix the bug"));
  let command =
    answer_text state ("`opencode --session " ^ known_id ^ "`")
  in
  check "code command stays copyable"
    (contains command known_id && not (contains command "@Fix the bug"));
  let fenced = answer_text state ("```\n" ^ known_id ^ "\n```") in
  check "fenced code never links"
    (contains fenced known_id && not (contains fenced "@Fix the bug"));
  check "code span exact id links"
    (answer_text state ("`" ^ known_id ^ "`") = "`@Fix the bug`");
  (* empty answer: no markdown rows, padded fills only *)
  check "empty answer no rows"
    (Tui_pixel.btw_answer_lines ~theme ~width:100 "" = []);
  check "empty answer scroll total is the two fills"
    (Tui_pixel.btw_scroll_total ~theme ~width:100 "" = 2);
  check "scroll total is rows + fills"
    (Tui_pixel.btw_scroll_total ~theme ~width:100
       ~session_label:(Tui_app.session_link_label_of state)
       ("See " ^ known_id)
     = 3);

  (* --- markdown_session_link_at: wrapped label, both rows --- *)
  let label_of id = if id = known_id then Some "Fix the bug" else None in
  let at ~row ~col =
    Tui_message.markdown_session_link_at ~session_label:label_of ~width:14
      ~row ~col ("See " ^ known_id ^ " now please")
  in
  let rows =
    Tui_message.markdown_lines ~color:false ~session_label:label_of
      ~width:14 ("See " ^ known_id ^ " now please")
  in
  check "wrapped label splits rows"
    (List.length rows >= 2
     && contains (List.nth rows 0) "@Fix"
     && contains (List.nth rows 1) "bug");
  check "click first segment resolves" (at ~row:0 ~col:5 = Some known_id);
  check "click wrapped segment resolves" (at ~row:1 ~col:1 = Some known_id);
  check "click off link resolves nothing" (at ~row:0 ~col:1 = None);
  check "click past link resolves nothing" (at ~row:1 ~col:6 = None);
  check "no resolver resolves nothing"
    (Tui_message.markdown_session_link_at ~width:14 ~row:0 ~col:5
       ("See " ^ known_id)
     = None);

  (* --- btw_link_at geometry matches the rendered dialog --- *)
  let answer = "See " ^ known_id ^ " now" in
  let state = Tui_app.open_btw (make_state ()) ~question:"why?" ~answer in
  let lines = image_lines state in
  let lx, ly = find_cell lines "@Fix the bug" in
  let link_at ~x ~y =
    Tui_pixel.btw_link_at ~new_designs:true ~theme ~width:100 ~height:30
      ~session_label:(Tui_app.session_link_label_of state)
      ~question:"why?" ~answer ~x ~y ()
  in
  check "btw_link_at label cell" (link_at ~x:(lx + 2) ~y:ly = Some known_id);
  check "btw_link_at off link" (link_at ~x:(lx - 3) ~y:ly = None);
  check "btw_link_at top fill row" (link_at ~x:lx ~y:(ly - 1) = None);
  check "btw_link_at bottom fill row" (link_at ~x:lx ~y:(ly + 1) = None);
  check "btw_link_at inset" (link_at ~x:(lx - 7) ~y:ly = None);

  (* legacy footer geometry (pad + footer + pad tail, and the
     stacked two-row footer under width 60) resolves the same *)
  List.iter
    (fun (w, h) ->
      let lines =
        Tui_notty.render_to_string ~width:w ~height:h
          (Tui_pixel.btw_image ~new_designs:false ~theme ~width:w
             ~height:h
             ~session_label:(Tui_app.session_link_label_of state)
             ~copied:false ~question:"why?" ~answer ())
        |> String.split_on_char '\n'
      in
      let lx, ly = find_cell lines "@Fix the bug" in
      check
        (Printf.sprintf "legacy btw_link_at %dx%d" w h)
        (Tui_pixel.btw_link_at ~new_designs:false ~theme ~width:w
           ~height:h
           ~session_label:(Tui_app.session_link_label_of state)
           ~question:"why?" ~answer ~x:(lx + 2) ~y:ly ()
         = Some known_id))
    [ (100, 30); (50, 30) ];

  (* --- end-to-end mouse: plain click navigates + closes --- *)
  let state', action = click state (lx + 2, ly) in
  check "plain click activates session"
    (action = Tui_app.Activate_session known_id);
  check "plain click closes btw panel" (state'.Tui_app.panel = None);
  (* off-link plain click: panel stays, no navigation *)
  let state', action = click state (lx - 3, ly) in
  check "off-link click does not navigate"
    (action = Tui_app.Continue
     && Option.map fst state'.Tui_app.panel = Some Tui_app.Btw);
  (* drag: press on the link, release off it *)
  let state', _ =
    Tui_app.step_term_event state (`Mouse (`Press `Left, (lx + 2, ly), []))
  in
  let state', action =
    Tui_app.step_term_event state'
      (`Mouse (`Release, (lx + 8, ly), []))
  in
  check "drag does not navigate"
    (action <> Tui_app.Activate_session known_id
     && Option.map fst state'.Tui_app.panel = Some Tui_app.Btw);
  (* press two cells away, release on the link: inside the
     tolerant plain_click window but not an exact plain click *)
  let state', _ =
    Tui_app.step_term_event state (`Mouse (`Press `Left, (lx, ly), []))
  in
  let state', action =
    Tui_app.step_term_event state'
      (`Mouse (`Release, (lx + 2, ly), []))
  in
  check "offset press does not navigate"
    (action <> Tui_app.Activate_session known_id
     && Option.map fst state'.Tui_app.panel = Some Tui_app.Btw);
  (* modifier release does not navigate *)
  let state', _ =
    Tui_app.step_term_event state (`Mouse (`Press `Left, (lx + 2, ly), []))
  in
  let state', action =
    Tui_app.step_term_event state'
      (`Mouse (`Release, (lx + 2, ly), [ `Ctrl ]))
  in
  check "ctrl click does not navigate"
    (action <> Tui_app.Activate_session known_id
     && Option.map fst state'.Tui_app.panel = Some Tui_app.Btw);

  (* a URL elsewhere in the answer does not steal the click:
     the session link wins over URL handling *)
  let url_answer =
    "See https://example.com and " ^ known_id ^ " now"
  in
  let state_url =
    Tui_app.open_btw (make_state ()) ~question:"why?" ~answer:url_answer
  in
  let lx, ly = find_cell (image_lines state_url) "@Fix the bug" in
  let state', action = click state_url (lx + 2, ly) in
  check "session link wins over URL handling"
    (action = Tui_app.Activate_session known_id
     && state'.Tui_app.panel = None);

  (* --- scrolled answer: End/wheel reach the padded bottom,
     and the link at the bottom still clicks through --- *)
  let long_answer =
    (List.init 40 (fun i -> "- line " ^ string_of_int i)
     |> String.concat "\n")
    ^ "\n\nSee " ^ known_id ^ " now"
  in
  let state =
    Tui_app.open_btw (make_state ()) ~question:"why?" ~answer:long_answer
  in
  let total =
    Tui_pixel.btw_scroll_total ~theme ~width:100
      ~session_label:(Tui_app.session_link_label_of state) long_answer
  in
  let max_height = Tui_screens.btw_max_height ~terminal_height:30 in
  let bottom = total - max_height in
  check "long answer scrolls" (bottom > 0);
  let state_end, _ =
    Tui_app.step_term_event state (`Key (`End, []))
  in
  check "End reaches padded bottom"
    (state_end.Tui_app.screen_scroll = bottom);
  let state_wheel = ref state in
  for _ = 1 to 80 do
    let next, _ =
      Tui_app.step_term_event !state_wheel
        (`Mouse (`Press (`Scroll `Down), (50, 15), []))
    in
    state_wheel := next
  done;
  check "wheel clamps at padded bottom"
    (!state_wheel.Tui_app.screen_scroll = bottom);
  let lines = image_lines state_end in
  let lx, ly = find_cell lines "@Fix the bug" in
  let state', action = click state_end (lx + 2, ly) in
  check "scrolled plain click activates session"
    (action = Tui_app.Activate_session known_id
     && state'.Tui_app.panel = None);
  print_endline "btwlinks ok"

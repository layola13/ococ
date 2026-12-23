(* par581: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/{sidebar,form}.tsx, feature-plugins/sidebar/*,
   feature-plugins/system/diff-viewer{,-file-tree,-file-menu,
   -image}.tsx + diff-viewer-file-tree-utils.ts,
   component/patch-diff.tsx, util/{diff,form}.ts,
   mini/{form,prompt,permission,session,variant,catalog}.shared.ts,
   mini/{footer.form,footer.width,mono,splash,verbosity,
   runtime.queue,runtime.boot}.tsx/ts, core session/diff.ts).

   Gap fixed: the mini form content was painted whole, so a
   long choice list grew the footer past the min(17, terminal)
   rows footer.ts/footer.form.tsx allocate, and pgup/pgdn --
   advertised in the compact hints -- did nothing.  The content
   now windows in a scrollbox between title and hints:
   pgup/pgdn page by the viewport (even editing/unsupported,
   after escape), a field/selection change reveals the
   selected row (revealChoice), and a digit whose row is
   offscreen only selects + reveals it (choose).  The rest of
   the lane rescanned already matching (sidebar sections,
   diff tree/menu/image/help, util diff/form, mini
   verbosity/footer-width/mono/splash/queue). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par581: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let any_line needle lines = List.exists (fun line -> contains line needle) lines

let long_field () =
  Form_present.make_field ~key:"pick" ~title:"Pick one"
    ~options:
      (List.init 30 (fun i ->
           let label = Printf.sprintf "opt%02d" (i + 1) in
           (label, label, None)))
    "string"

let other_field () =
  Form_present.make_field ~key:"other" ~title:"Other" "string"

let state_with view =
  let session = Session.create_new ~title:"Root" () in
  let state = Mini_live.create session in
  { state with Mini_live.form_view = Some view }

let lines_of state =
  match state.Mini_live.form_view with
  | Some view ->
      Mini_live.form_view_lines ~scroll:state.Mini_live.form_scroll
        ~width:80 ~height:24 ~mono:false view
  | None -> []

let step state key =
  fst (Mini_live.step_key ~width:80 ~height:24 state key)

(* --- window: 30 options in a 24-row terminal paint the
       16-row form body (17 footer rows minus statusline),
       question + first 9 options, hints last-but-gap --- *)

let () =
  let view =
    Form_present.create_view ~title:"Ask"
      ~fields:[ long_field (); other_field () ]
  in
  let state = state_with view in
  let lines = lines_of state in
  check "form window caps at body rows" (List.length lines = 16);
  check "form window shows question" (any_line "Pick one" lines);
  check "form window shows opt09" (any_line "opt09" lines);
  check "form window hides opt10" (not (any_line "opt10" lines));
  check "form window keeps hints" (any_line "enter choose" lines)

(* --- pgup/pgdn page by the 11-row viewport, clamped --- *)

let () =
  let view =
    Form_present.create_view ~title:"Ask"
      ~fields:[ long_field (); other_field () ]
  in
  let state = state_with view in
  let state = step state Mini.Page_down in
  check "pgdn scrolls one viewport" (state.Mini_live.form_scroll = 11);
  let lines = lines_of state in
  check "pgdn shows opt10" (any_line "opt10" lines);
  check "pgdn shows opt20" (any_line "opt20" lines);
  check "pgdn hides opt21" (not (any_line "opt21" lines));
  let state = step state Mini.Page_down in
  check "pgdn clamps at content end" (state.Mini_live.form_scroll = 21);
  let lines = lines_of state in
  check "pgdn end shows opt30" (any_line "opt30" lines);
  let state = step state Mini.Page_up in
  check "pgup scrolls back one viewport"
    (state.Mini_live.form_scroll = 10);
  let state = step state Mini.Page_up in
  check "pgup clamps at top" (state.Mini_live.form_scroll = 0)

(* --- selection change reveals the row (revealChoice) --- *)

let () =
  let view =
    Form_present.create_view ~title:"Ask"
      ~fields:[ long_field (); other_field () ]
  in
  let state = state_with view in
  let state =
    List.fold_left (fun state _ -> step state Mini.Down) state
      (List.init 9 (fun i -> i))
  in
  (match state.Mini_live.form_view with
   | Some view -> check "down selects tenth" (view.selected = 9)
   | None -> check "down keeps form" false);
  check "reveal scrolls one row" (state.Mini_live.form_scroll = 1);
  check "revealed row visible" (any_line "opt10" (lines_of state));
  (* paging away is not undone by the paint: no selection
     change, no reveal *)
  let state = step state Mini.Page_down in
  check "pgdn after reveal stays paged"
    (state.Mini_live.form_scroll = 12)

(* --- digit on an offscreen row only selects + reveals --- *)

let () =
  let view =
    Form_present.create_view ~title:"Ask"
      ~fields:[ long_field (); other_field () ]
  in
  let state = state_with view in
  let state = step state Mini.Page_down in
  let state = step state (Mini.Char "1") in
  (match state.Mini_live.form_view with
   | Some view ->
       check "offscreen digit selects" (view.selected = 0);
       check "offscreen digit does not pick/advance" (view.tab = 0)
   | None -> check "offscreen digit keeps form" false);
  check "offscreen digit reveals" (state.Mini_live.form_scroll = 2);
  check "offscreen digit row visible" (any_line "opt01" (lines_of state));
  (* the same digit, now visible, picks and advances *)
  let state = step state (Mini.Char "1") in
  (match state.Mini_live.form_view with
   | Some view -> check "visible digit picks" (view.tab = 1)
   | None -> check "visible digit keeps form" false)

(* --- short forms paint whole, as before --- *)

let () =
  let field =
    Form_present.make_field ~key:"pick" ~title:"Pick one"
      ~options:[ ("a", "Alpha", None); ("b", "Beta", None) ]
      "string"
  in
  let view =
    Form_present.create_view ~title:"Ask" ~fields:[ field; other_field () ]
  in
  let lines =
    Mini_live.form_view_lines ~width:80 ~height:24 ~mono:false view
  in
  check "short form whole" (List.length lines = 9);
  check "short form rows" (any_line "Alpha" lines && any_line "Beta" lines)

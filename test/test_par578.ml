(* par578: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, prompt/{attachment,
   codec,content,display,directory-completion,
   directory-recents,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   feature-plugins/{home,prompt}/footer.tsx,
   feature-plugins/prompt/{btw,goal}.tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   scripts-tab,terminals-tab}.tsx/ts, editor.ts).

   Gap fixed: the placeholder example re-rolled on every
   ordinary submit.  The original picks it when the Prompt
   mounts, when its sessionID changes (the session route is
   keyed by session; home mounts its own Prompt), and on
   entering shell mode (component/prompt/index.tsx store init,
   the sessionID effect, the "!" layer) -- a submit inside a
   session keeps the mounted composer's example, while a home
   submit (ordinary, shell, or queued) navigates to the new
   session route and remounts.  The replica re-rolled in
   submit_prompt_inner unconditionally and never on
   switch_session, so the example changed after every send in
   a session and stayed put across session/tab switches.
   The rest pins edge semantics probed in this lane that
   earlier lines did not pin. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par578: " ^ name)

let make_state ?title () =
  let session =
    match title with
    | Some title -> Session.create_new ~title ()
    | None -> Session.create_new ()
  in
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  (session, Tui_app.create ~width:120 ~height:36 tui)

let placeholder state = (Tui_app.tui state).Tui.placeholder_index

let with_placeholder state index =
  let app = state.Tui_app.live.app in
  {
    state with
    Tui_app.live =
      {
        state.Tui_app.live with
        app =
          { app with tui = { app.tui with Tui.placeholder_index = index } };
      };
  }

(* The next Random.int 3 from a fixed seed, so a re-roll is
   observable: set the index to a different value, re-seed, act,
   and the index must land on the seeded pick. *)
let seeded_pick seed =
  Random.init seed;
  Random.int 3

let arm seed state =
  let pick = seeded_pick seed in
  let state = with_placeholder state ((pick + 1) mod 3) in
  Random.init seed;
  (pick, state)

(* --- placeholder: session switch re-rolls, same session keeps --- *)

let () =
  let _session, state = make_state ~title:"Par578" () in
  let other = Session.create_new ~title:"Par578 other" () in
  let pick, state = arm 5781 state in
  let state = Tui_app.switch_session state other in
  check "switch re-rolls placeholder" (placeholder state = pick);
  let pick, state = arm 5782 state in
  let state = Tui_app.switch_session state other in
  check "same-session switch keeps placeholder"
    (placeholder state = (pick + 1) mod 3)

(* --- placeholder: submit inside a session keeps, home submit
       (ordinary and shell) re-rolls --- *)

let () =
  let session, state = make_state ~title:"Par578" () in
  Session.add_user session "first question";
  let pick, state = arm 5783 state in
  let state, _ = Tui_app.submit_prompt state "second question" in
  check "session submit keeps placeholder"
    (placeholder state = (pick + 1) mod 3)

let () =
  let _session, state = make_state () in
  let pick, state = arm 5784 state in
  let state, _ = Tui_app.submit_prompt state "first question" in
  check "home submit re-rolls placeholder" (placeholder state = pick)

let () =
  let _session, state = make_state () in
  let pick, state = arm 5785 state in
  let state =
    {
      state with
      Tui_app.input =
        {
          (Tui_input.of_text "ls") with
          Tui_input.mode = Tui_input.Shell;
        };
    }
  in
  let state, action = Tui_app.step_input state Tui_input.Enter in
  check "home shell submit is a shell command"
    (action = Tui_app.Shell_command "ls");
  check "home shell submit re-rolls placeholder"
    (placeholder state = pick)

(* --- component/prompt/metadata.tsx promptMetadataLayout:
       candidates shed auto first, then the provider; variant
       and limit stay in every candidate and in the truncated
       suffix, and the model truncates to at least 9 cells --- *)

let () =
  let session = Session.create_new ~title:"par578 meta" () in
  let tui =
    Tui.create ~agent:"build" ~model:"model-xyz-long"
      ~model_label:"model-xyz-long" ~provider:"prov"
      ~provider_label:"prov" ~variant:"high" ~auto:true
      ~limit_label:("10% left", false) ~directory:"/tmp"
      ~color_enabled:false session
  in
  let visible width =
    Tui.metadata_visible ~width ~terminal_width:80 tui
  in
  check "meta full row"
    (visible 49
     = "Build auto \194\183 model-xyz-long prov \194\183 high  10% left");
  check "meta sheds auto first"
    (visible 48
     = "Build \194\183 model-xyz-long prov \194\183 high  10% left");
  check "meta sheds provider second"
    (visible 43
     = "Build \194\183 model-xyz-long \194\183 high  10% left");
  check "meta truncates model keeping variant and limit"
    (visible 30
     = "Build \194\183 model-xy\226\128\166 \194\183 high  10% left")

(* --- routes/session/composer/tabs.ts busyTab: subagents win
       even under the script that started them, then scripts,
       then shell, else subagents --- *)

let () =
  let busy = Tui_sidebar.busy_tab in
  check "busy subagents first"
    (busy ~scripts:2 ~images:0 ~videos:0 ~subagents:1 ~shells:1
     = Tui_sidebar.Subagents);
  check "busy scripts second"
    (busy ~scripts:1 ~images:0 ~videos:0 ~subagents:0 ~shells:1
     = Tui_sidebar.Jobs);
  check "busy shell third"
    (busy ~scripts:0 ~images:0 ~videos:0 ~subagents:0 ~shells:1
     = Tui_sidebar.Shell);
  check "busy default subagents"
    (busy ~scripts:0 ~images:0 ~videos:0 ~subagents:0 ~shells:0
     = Tui_sidebar.Subagents)

(* --- prompt/parse.ts parseFileLineRange: "#7-3" runs to the
       end (end before start is no end), "#0-" is the single
       line 0 (Number("")), a leading hash is no range --- *)

let () =
  let parse = Tui_util.parse_file_line_range in
  let range input = (parse input).Tui_util.line_range in
  check "range reversed end is open" (range "a.txt#7-3" = Some (7., None));
  check "range zero open is line zero"
    (range "a.txt#0-" = Some (0., Some 0.));
  check "range single zero" (range "a.txt#0" = Some (0., Some 0.));
  check "range leading zeros" (range "a.txt#007-009" = Some (7., Some 9.));
  check "range leading hash none" (range "#7" = None);
  check "range bare hash none" (range "a.txt#" = None);
  check "range base kept" ((parse "a#b.txt#3").Tui_util.base = "a#b.txt")

(* --- prompt/reference-completion.ts mentionSearchBase: a
       bare trailing hash strips only past one character --- *)

let () =
  let base = Tui_input.mention_search_base in
  check "mention base lone hash" (base "#" = "#");
  check "mention base trailing hash" (base "a#" = "a");
  check "mention base double hash" (base "a##" = "a#");
  check "mention base line range" (base "a#3-5" = "a")

(* --- prompt/attachment.ts attachmentKind: PDF needs the
       semicolon after the mime, an image needs the slash --- *)

let () =
  check "label pdf without semicolon unsupported"
    (Prompt_attach.label_for [] "data:application/pdf" = None);
  check "label pdf with semicolon"
    (Prompt_attach.label_for [] "data:application/pdf;base64,x"
     = Some "[PDF 1]");
  check "label image without slash unsupported"
    (Prompt_attach.label_for [] "data:image" = None);
  check "label video data uri"
    (Prompt_attach.label_for [] "data:video/webm;base64,x"
     = Some "[Video 1]")

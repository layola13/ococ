(* par706: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   routes/session/index.tsx startup effect,
   component/prompt/index.tsx submitInner;
   recent test_par686/690/694/698/702.ml checked first).

   Gap fixed: the --prompt auto-submit bypassed the composer.
   The original effects wait for a current agent and model and
   for the composer to still hold the exact startup text, then
   fire once through PromptRef.submit, so submitInner clears
   the composer, records history, and runs its exit-word,
   blank, argument-slash and model-unavailable arms.  The
   replica's wiring loop gated only on a model and called
   submit_prompt directly: with no agent yet the one attempt
   was spent on a silent no-op, an ordinary prompt stayed in
   the composer after sending (ready to send again) with no
   history entry, "exit" and a blank prompt went to the model,
   and an unavailable model was never refused.  The attempt
   now goes through Tui_app.startup_auto_submit, which keeps
   waiting until agent/model/text line up and then replays the
   composer's own Enter; a refusal (open autocomplete, a form
   or permission disabling the prompt) is still the one
   attempt, as sent=true precedes r.submit() in the original.
   The editor-context subsystem, the ses_ mention click, the
   composer draft media strip and mini submitting/inspector
   remain the known gaps recorded earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par706: " ^ name)

(* history appends write prompt-history.jsonl under the state
   dir; keep them in a scratch home *)
let () =
  let tmp =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "par706-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir tmp 0o755 with Unix.Unix_error _ -> ());
  Unix.putenv "HOME" tmp;
  Unix.putenv "XDG_STATE_HOME" (Filename.concat tmp "state");
  Unix.putenv "XDG_CONFIG_HOME" (Filename.concat tmp "config");
  Unix.putenv "XDG_DATA_HOME" (Filename.concat tmp "data")

let model_entry provider_id model_id : Tui_dialog.model_entry =
  {
    provider_id;
    provider_name = provider_id;
    model_id;
    name = model_id;
    favorite = false;
    free = false;
    detail_text = None;
    recent_rank = None;
    favorite_rank = None;
    family = None;
    variants = [];
    facts_text = "";
    deprecated = false;
  }

let make_state ?(agent = "build") ?(model = "m0") ?(models = []) session text =
  let tui =
    Tui.create ~agent ~model ~provider:"p0" ~directory:"/tmp"
      ~color_enabled:false session
  in
  let state = Tui_app.create ~width:80 ~height:24 ~models tui in
  { state with Tui_app.input = Tui_input.of_text text }

let history_texts state =
  List.map
    (fun (entry : Tui_input.history_entry) -> entry.text)
    state.Tui_app.input.Tui_input.history

let () =
  (* --- the effect keeps waiting: no agent, no model, or an
     edited composer is not the one attempt --- *)
  let session = Session.create_new ~title:"par706 wait" () in
  check "no agent waits"
    (Tui_app.startup_auto_submit
       (make_state ~agent:"" session "hello")
       "hello"
     = None);
  check "no model waits"
    (Tui_app.startup_auto_submit
       (make_state ~model:"" session "hello")
       "hello"
     = None);
  check "edited text waits"
    (Tui_app.startup_auto_submit (make_state session "hello!") "hello"
     = None);
  check "waiting admits nothing" (Session.history session = [])

let () =
  (* --- an ordinary prompt submits through the composer: it
     clears, history records it, the user row admits once --- *)
  let session = Session.create_new ~title:"par706 send" () in
  let state = make_state session "hello startup" in
  match Tui_app.startup_auto_submit state "hello startup" with
  | Some (state, Tui_app.Submit prompt) ->
      check "submit text" (prompt = "hello startup");
      check "composer cleared"
        (state.Tui_app.input.Tui_input.text = "");
      check "history recorded" (history_texts state = [ "hello startup" ]);
      check "one user row"
        (List.length (Session.history session) = 1)
  | _ -> check "ordinary startup submits" false

let () =
  (* --- a consecutive duplicate is not recorded twice
     (history.tsx isDuplicateEntry), the composer still clears --- *)
  let session = Session.create_new ~title:"par706 dup" () in
  let state = make_state session "hello startup" in
  let entry : Tui_input.history_entry =
    {
      text = "hello startup";
      mode = Tui_input.Normal;
      pasted = [];
      mentions = [];
      files = [];
    }
  in
  let state =
    {
      state with
      Tui_app.input =
        { state.Tui_app.input with Tui_input.history = [ entry ] };
    }
  in
  match Tui_app.startup_auto_submit state "hello startup" with
  | Some (state, Tui_app.Submit _) ->
      check "duplicate not re-recorded"
        (history_texts state = [ "hello startup" ]
        && state.Tui_app.input.Tui_input.text = "")
  | _ -> check "duplicate startup submits" false

let () =
  (* --- exit words and blank prompts run submitInner's arms,
     never the model --- *)
  let session = Session.create_new ~title:"par706 exit" () in
  (match
     Tui_app.startup_auto_submit (make_state session " exit ") " exit "
   with
   | Some (_, Tui_app.Exit) -> ()
   | _ -> check "exit word exits" false);
  check "exit admits nothing" (Session.history session = []);
  let session = Session.create_new ~title:"par706 blank" () in
  match Tui_app.startup_auto_submit (make_state session "   ") "   " with
  | Some (state, Tui_app.Continue) ->
      check "blank draft stays"
        (state.Tui_app.input.Tui_input.text = "   "
        && history_texts state = []
        && Session.history session = [])
  | _ -> check "blank startup is a no-op" false

let () =
  (* --- an unavailable model is refused with the draft kept
     and nothing recorded; an argument slash still runs
     locally ahead of that check, clearing the composer --- *)
  let session = Session.create_new ~title:"par706 unavailable" () in
  let models = [ model_entry "p0" "other" ] in
  (match
     Tui_app.startup_auto_submit
       (make_state ~models session "hello startup")
       "hello startup"
   with
   | Some (state, Tui_app.Continue) ->
       check "unavailable keeps draft"
         (state.Tui_app.input.Tui_input.text = "hello startup"
         && history_texts state = []
         && Session.history session = [])
   | _ -> check "unavailable startup refused" false);
  let session = Session.create_new ~title:"par706 cd" () in
  match
    Tui_app.startup_auto_submit (make_state ~models session "/cd /tmp")
      "/cd /tmp"
  with
  | Some (state, Tui_app.Cd_directory directory) ->
      check "argument slash runs" (directory = "/tmp");
      check "argument slash clears composer"
        (state.Tui_app.input.Tui_input.text = ""
        && history_texts state = [])
  | _ -> check "argument slash startup runs" false

let () =
  (* --- an open autocomplete is the one attempt: submitInner
     returns without sending and the effect never retries --- *)
  let session = Session.create_new ~title:"par706 popup" () in
  let state = make_state session "hello" in
  let state =
    {
      state with
      Tui_app.input =
        {
          state.Tui_app.input with
          Tui_input.autocomplete =
            Some
              {
                Tui_input.mode = Tui_input.Reference;
                index = 0;
                query = "hello";
                options = [];
                selected = 0;
                failed = false;
                confirming = None;
              };
        };
    }
  in
  match Tui_app.startup_auto_submit state "hello" with
  | Some (state, Tui_app.Continue) ->
      check "popup attempt sends nothing"
        (state.Tui_app.input.Tui_input.text = "hello"
        && history_texts state = []
        && Session.history session = [])
  | _ -> check "popup startup is consumed" false

let () =
  (* --- shell mode at the attempt runs as a shell submit:
     history keeps the shell entry, mode returns to normal --- *)
  let session = Session.create_new ~title:"par706 shell" () in
  let state = make_state session "ls -la" in
  let state =
    {
      state with
      Tui_app.input =
        { state.Tui_app.input with Tui_input.mode = Tui_input.Shell };
    }
  in
  match Tui_app.startup_auto_submit state "ls -la" with
  | Some (state, Tui_app.Shell_command command) ->
      check "shell command" (command = "ls -la");
      check "shell composer cleared to normal"
        (state.Tui_app.input.Tui_input.text = ""
        && state.Tui_app.input.Tui_input.mode = Tui_input.Normal
        && history_texts state = [ "ls -la" ])
  | _ -> check "shell startup runs" false

let () = print_endline "test_par706 ok"

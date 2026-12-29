open Ocaml_opencode_lib

(* Session-persistence family check (occx /resume + close-window
   history loss, owed to ococ):
   1. A never-prompted home draft must not be persisted on exit nor
      win --continue over a real session (original: session.create
      only on prompt submit, prompt/index.tsx; --continue lists
      limit 1 desc root non-archived, app.tsx). Legacy empty rows
      already in the database must not shadow the real session.
   2. A restored session paints its history on the first frame.
   3. Incremental persistence: the admitted user message and each
      settled step land before the turn ends, so a kill mid-stream
      keeps them (write-ahead on_turn_started + per-step settle in
      cli.ml; pinned here at the store layer: put_session of the
      user-only history, then of user+assistant, both survive a
      close/reopen without any exit persist). *)

let get_ok = function
  | Ok value -> value
  | Error error -> failwith (Store_wiring.error_to_string error)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let () =
  let dir = Filename.get_temp_dir_name () in
  let path =
    Filename.concat dir
      (Printf.sprintf "lion-sesspersist-%d.db" (Unix.getpid ()))
  in
  List.iter
    (fun file -> try Sys.remove file with Sys_error _ -> ())
    [ path; path ^ "-wal"; path ^ "-shm" ];
  let location = Store_wiring.default_location dir in
  let store = get_ok (Store_wiring.open_store ~location path) in
  let sessions = Store_wiring.sessions store in
  (* A real session with one settled round, persisted incrementally:
     first the admitted user message alone (write-ahead), then the
     assistant step. *)
  let real =
    Session.create ~location:{ Session.directory = dir; workspaceID = None }
      "ses_real"
  in
  Session.add_user real "persist me please";
  ignore (get_ok (Store_wiring.put_session store real));
  let model : Message.model_ref =
    { Message.id = "m1"; providerID = "p1"; variant = None }
  in
  ignore
    (Session.add_message real
       (Message.assistant_text ~agent:"build" ~model "kept answer"));
  ignore (get_ok (Store_wiring.put_session store real));
  assert (Session_store.is_persisted sessions "ses_real");
  assert (not (Session_store.is_draft sessions real));
  (* A home draft: created in memory, cached by on_session_changed,
     never prompted. It is a draft; the exit path must skip it. *)
  let draft =
    Session.create ~location:{ Session.directory = dir; workspaceID = None }
      "ses_draft"
  in
  ignore (Session_store.put sessions draft);
  assert (Session_store.is_draft sessions draft);
  assert (not (Session_store.is_persisted sessions "ses_draft"));
  (* An explicit create (API session.create) is persisted empty and
     is NOT a draft: exit persist may still update its metadata. *)
  let explicit = get_ok (Store_wiring.create_session store ~id:"ses_empty" ()) in
  assert (Session_store.is_persisted sessions "ses_empty");
  assert (not (Session_store.is_draft sessions explicit));
  (* Legacy pollution: an empty row newer than the real session
     (the old exit-persist wrote one per startup). --continue must
     still land on the real session, not the empty row. *)
  Unix.sleepf 0.01;
  let legacy =
    Session.create ~location:{ Session.directory = dir; workspaceID = None }
      "ses_legacy_empty"
  in
  ignore (get_ok (Store_wiring.put_session store legacy));
  (match Session_store.continue_candidate sessions ~directory:dir with
   | Some candidate ->
       assert (candidate.Session.id = "ses_real");
       assert (List.length (Session.history candidate) = 2)
   | None -> assert false);
  Store_wiring.close store;
  (* Reopen: incremental writes survive without any exit persist;
     the draft never landed. *)
  let store = get_ok (Store_wiring.open_store ~location path) in
  let sessions = Store_wiring.sessions store in
  assert (Session_store.get sessions "ses_draft" = None);
  (match Session_store.continue_candidate sessions ~directory:dir with
   | Some candidate ->
       assert (candidate.Session.id = "ses_real");
       assert (List.length (Session.history candidate) = 2);
       (* First frame after restore paints the history: no input or
          event needed. *)
       let tui =
         Tui.create ~agent:"build" ~model:"m1" ~provider:"p1"
           ~directory:dir candidate
       in
       let tabs =
         Tui_sidebar.create_tabs
           [ Tui_sidebar.make_tab (Session.id candidate) ]
           (Session.id candidate)
       in
       let state = Tui_app.create ~width:120 ~height:40 ~tabs tui in
       let frame =
         Tui_app.render_lines ~color:false ~width:120 ~height:40 state
         |> String.concat "\n"
       in
       assert (contains frame "persist me please");
       assert (contains frame "kept answer")
   | None -> assert false);
  Store_wiring.close store;
  List.iter
    (fun file -> try Sys.remove file with Sys_error _ -> ())
    [ path; path ^ "-wal"; path ^ "-shm" ];
  print_endline "test_sesspersist ok"

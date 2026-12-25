(* par274: composer/input-editing/autocomplete scan vs opencode
   v2.6.6 (component/prompt/{index,autocomplete}.tsx,
   prompt/{display,parse,directory-completion,
   directory-recents}.ts, config/keybind.ts).

   Already matched before this line: triggers, fuzzy ordering,
   directory completion, history, paste folding, shell mode,
   stash, metadata/placeholder geometry (par236/par267).

   Gaps fixed:
   - whitespace was the Rust White_Space set; the original is
     JS /\s/ + String.trim: U+FEFF counts, U+0085 does not.
     parseSlashHead's separator is the same /\s/, not ASCII.
   - clearPrompt draft retention measured code points; the
     original is trimmed JS .length (UTF-16 units).
   - /cd had no directory recents: supplemental "recent" rows
     on an empty query (deduped by absolute path against the
     searched listing), ctrl+d destructive arm/confirm remove
     (prompt.autocomplete.destructive), persistence in
     state/latest/tui/directory-recents.json keyed by project,
     touched under the source project on a successful cd.
   - /cd itself never ran: session.cd only toasted its own
     command string. It now moves the session (session.move
     semantics via the wiring hook) and toasts
     "Failed to change directory" on error; build_data follows
     the current session location so completion roots move. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par274: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then false
    else if String.sub haystack i n = needle then true
    else go (i + 1)
  in
  n = 0 || go 0

let mkdir path =
  try Unix.mkdir path 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()

let feff = "\239\187\191" (* U+FEFF *)
let nel = "\194\133" (* U+0085 *)
let nbsp = "\194\160" (* U+00A0 *)

let () =
  (* --- JS whitespace set --- *)
  check "FEFF is JS whitespace" (Tui_input.is_whitespace_cp 0xFEFF);
  check "NEL is not JS whitespace" (not (Tui_input.is_whitespace_cp 0x85));
  check "trim strips FEFF"
    (Tui_input.trim_unicode (feff ^ "hi" ^ feff) = "hi");
  check "trim keeps NEL"
    (Tui_input.trim_unicode (nel ^ "hi" ^ nel) = nel ^ "hi" ^ nel);
  check "collapse FEFF run"
    (Tui_input.collapse_whitespace ("a" ^ feff ^ feff ^ "b") = "a b");
  (* mention trigger: FEFF before @ opens, NEL does not *)
  let candidates = Tui_input.no_candidates in
  let opens text =
    (Tui_input.refresh_autocomplete (Tui_input.of_text text) candidates)
      .Tui_input.autocomplete
    <> None
  in
  check "mention after FEFF" (opens ("x" ^ feff ^ "@a"));
  check "mention after NEL stays closed" (not (opens ("x" ^ nel ^ "@a")));
  check "mention query FEFF hides" (not (opens ("@a" ^ feff ^ "b")));
  (* parseSlashHead separator is /\s/ *)
  check "slash head NBSP separator"
    (Tui_app.parse_slash_head ("/cd" ^ nbsp ^ "/tmp")
     = Some ("cd", "/tmp"));
  check "slash head FEFF separator"
    (Tui_app.parse_slash_head ("/cd" ^ feff ^ "/tmp")
     = Some ("cd", "/tmp"));
  check "slash head NEL is not a separator"
    (Tui_app.parse_slash_head ("/cd" ^ nel ^ "/tmp")
     = Some ("cd" ^ nel ^ "/tmp", ""));

  (* --- clearPrompt retention is UTF-16 length --- *)
  let emoji = "\240\159\152\128" (* U+1F600, 2 UTF-16 units *) in
  let ten = String.concat "" (List.init 10 (fun _ -> emoji)) in
  let cleared = Tui_input.clear_prompt (Tui_input.of_text ten) in
  check "10 astral chars = 20 UTF-16 units, draft retained"
    (List.length cleared.Tui_input.history = 1);
  let nine = String.concat "" (List.init 9 (fun _ -> emoji)) in
  let cleared = Tui_input.clear_prompt (Tui_input.of_text nine) in
  check "9 astral chars = 18 UTF-16 units, draft dropped"
    (cleared.Tui_input.history = []);

  (* --- directory recents in /cd completion --- *)
  let root =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "par274-%d" (Unix.getpid ()))
  in
  mkdir root;
  mkdir (Filename.concat root "alpha");
  mkdir (Filename.concat root "beta");
  let home = Filename.concat root "home" in
  mkdir home;
  mkdir (Filename.concat home "proj");
  Unix.putenv "HOME" home;
  let recent_alpha = Filename.concat root "alpha" in
  let candidates =
    {
      Tui_input.no_candidates with
      directory_root = root;
      directory_recents =
        [ Filename.concat home "proj"; recent_alpha; home ];
    }
  in
  let options_of text =
    let state =
      Tui_input.refresh_autocomplete (Tui_input.of_text text) candidates
    in
    match state.Tui_input.autocomplete with
    | Some ac -> ac
    | None -> failwith ("no autocomplete for " ^ text)
  in
  let ac = options_of "/cd " in
  let values =
    List.map (fun (o : Tui_input.completion_option) -> o.value) ac.options
  in
  (* recents first (home-relative values), searched alpha/ deduped
     against the recent absolute, beta/ and home/ follow *)
  check
    ("recents prepended and deduped: " ^ String.concat "," values)
    (values = [ "~/proj"; recent_alpha; "~"; "beta/" ]);
  check "recent rows described recent"
    (List.for_all
       (fun (o : Tui_input.completion_option) ->
         o.description = Some "recent")
       (List.filteri (fun i _ -> i < 3) ac.options));
  check "searched rows carry no recent description"
    (List.for_all
       (fun (o : Tui_input.completion_option) -> o.description = None)
       (List.filteri (fun i _ -> i >= 3) ac.options));
  (* non-empty query: no supplemental recents *)
  let ac = options_of "/cd b" in
  check "query hides recents"
    (List.map (fun (o : Tui_input.completion_option) -> o.value) ac.options
     = [ "beta/" ]);
  (* directoryRecentValue *)
  check "recent value home"
    (Tui_input.directory_recent_value ~home home = "~");
  check "recent value under home"
    (Tui_input.directory_recent_value ~home (home ^ "/proj") = "~/proj");
  check "recent value outside home"
    (Tui_input.directory_recent_value ~home "/etc" = "/etc");
  check "recent value sibling prefix is not under home"
    (Tui_input.directory_recent_value ~home (home ^ "x/proj")
     = home ^ "x/proj");

  (* --- ctrl+d destructive arm / confirm / remove --- *)
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/cd ") candidates
  in
  check "destructive row selected"
    (Tui_input.autocomplete_destructive_selected state);
  let state, action =
    Tui_input.step_with_candidates state candidates Tui_input.Ctrl_d
  in
  check "first ctrl+d arms only" (action = Tui_input.Continue);
  (match state.Tui_input.autocomplete with
   | Some ac ->
       check "confirming armed on first recent"
         (ac.confirming = Some (Filename.concat home "proj"));
       check "options unchanged while armed" (List.length ac.options = 4)
   | None -> check "popup stays open while armed" false);
  (* moving disarms *)
  let moved, _ =
    Tui_input.step_with_candidates state candidates Tui_input.Down
  in
  (match moved.Tui_input.autocomplete with
   | Some ac -> check "move disarms confirm" (ac.confirming = None)
   | None -> check "move keeps popup" false);
  (* second ctrl+d removes and reports *)
  let state, action =
    Tui_input.step_with_candidates state candidates Tui_input.Ctrl_d
  in
  check "second ctrl+d removes recent"
    (action
     = Tui_input.Remove_directory_recent (Filename.concat home "proj"));
  (match state.Tui_input.autocomplete with
   | Some ac ->
       check "row gone after remove" (List.length ac.options = 3);
       check "confirming cleared after remove" (ac.confirming = None);
       check "selection clamped" (ac.selected = 0)
   | None -> check "popup stays open after remove" false);
  (* typing (query change) disarms *)
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/cd ") candidates
  in
  let state, _ =
    Tui_input.step_with_candidates state candidates Tui_input.Ctrl_d
  in
  let state, _ =
    Tui_input.step_with_candidates state candidates (Tui_input.Char "b")
  in
  (match state.Tui_input.autocomplete with
   | Some ac -> check "query change disarms" (ac.confirming = None)
   | None -> check "typing keeps directory popup" false);
  (* ctrl+d on a searched (non-recent) row is not destructive *)
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/cd b") candidates
  in
  check "searched row not destructive"
    (not (Tui_input.autocomplete_destructive_selected state));

  (* --- confirming row renders the confirm text --- *)
  let session = Session.create_new ~title:"Par274" () in
  Session.add_user session "first question";
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0" ~directory:root
      ~color_enabled:false session
  in
  let app = Tui_app.create ~width:100 ~height:30 ~candidates tui in
  let app, _ =
    List.fold_left
      (fun (app, _) key -> Tui_app.step_input app key)
      (app, Tui_app.Continue)
      [
        Tui_input.Char "/";
        Tui_input.Char "c";
        Tui_input.Char "d";
        Tui_input.Char " ";
      ]
  in
  let rendered =
    Tui_app.render_lines ~color:false ~width:100 ~height:30 app
    |> String.concat "\n"
  in
  check "recent row rendered" (contains rendered "~/proj");
  check "recent description rendered" (contains rendered "recent");
  let app, _ = Tui_app.step_input app Tui_input.Ctrl_d in
  let rendered =
    Tui_app.render_lines ~color:false ~width:100 ~height:30 app
    |> String.concat "\n"
  in
  check "confirm row rendered"
    (contains rendered "Press ctrl+d to confirm");
  let app, action = Tui_app.step_input app Tui_input.Ctrl_d in
  check "app action removes recent"
    (action
     = Tui_app.Directory_recent_remove (Filename.concat home "proj"));
  check "candidates pruned in app state"
    (not
       (List.mem (Filename.concat home "proj")
          app.Tui_app.candidates.Tui_input.directory_recents));

  (* --- /cd submits as Cd_directory, empty arg errors --- *)
  let _, action = Tui_app.submit_prompt app "/cd /tmp" in
  check "cd action" (action = Tui_app.Cd_directory "/tmp");
  (* /cd moves the CURRENT session in place: switch_session onto
     the same id must land the new directory (footer/completion
     root), not keep the old live tui wholesale *)
  session.Session.location <-
    { Session.directory = "/tmp/elsewhere"; workspaceID = None };
  let app = Tui_app.switch_session app session in
  check "same-session switch lands cd directory"
    ((Tui_app.tui app).Tui.directory = "/tmp/elsewhere");
  let _, action = Tui_app.submit_prompt app ("/cd" ^ nbsp ^ "/tmp") in
  check "cd NBSP separator action" (action = Tui_app.Cd_directory "/tmp");
  let state, action = Tui_app.submit_prompt app "/cd" in
  check "cd empty stays" (action = Tui_app.Continue);
  check "cd empty toast"
    (contains
       (Tui_app.render_lines ~color:false ~width:100 ~height:30 state
        |> String.concat "\n")
       "Directory is required");

  (* --- recents persistence shape --- *)
  let state_dir = Filename.concat root "state" in
  mkdir state_dir;
  Unix.putenv "XDG_STATE_HOME" state_dir;
  (* Platform.Paths may cache; only assert the pure list/touch
     round-trip when the path lands under our temp state *)
  let path = Tui_wiring.directory_recents_path () in
  if contains path state_dir then begin
    Tui_wiring.directory_recents_touch "proj1" "/a";
    Tui_wiring.directory_recents_touch "proj1" "/b";
    Tui_wiring.directory_recents_touch "proj1" "/a";
    Tui_wiring.directory_recents_touch "proj2" "/c";
    check "touch dedups, most recent first"
      (Tui_wiring.directory_recents_list "proj1" = [ "/a"; "/b" ]);
    check "projects isolated"
      (Tui_wiring.directory_recents_list "proj2" = [ "/c" ]);
    Tui_wiring.directory_recents_remove "proj1" "/a";
    check "remove drops one"
      (Tui_wiring.directory_recents_list "proj1" = [ "/b" ]);
    check "remove keeps other projects"
      (Tui_wiring.directory_recents_list "proj2" = [ "/c" ]);
    for i = 1 to 12 do
      Tui_wiring.directory_recents_touch "proj1"
        (Printf.sprintf "/d%d" i)
    done;
    check "touch caps at 10"
      (List.length (Tui_wiring.directory_recents_list "proj1") = 10)
  end;
  print_endline "par274 ok"

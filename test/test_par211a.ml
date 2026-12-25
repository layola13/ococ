(* par211a: stash flock/watch multi-terminal sync (prompt/stash.tsx
   + util/flock.ts + util/watch.ts) and program-status done/error
   (context/program-status.ts + session-tabs.tsx terminal-results).
   Cases mirror packages/tui/test/context/program-status.test.ts and
   the session-tabs program-status tests. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par211a: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

module PS = Tui_program_status

let pending id ?title state =
  { PS.session_id = id; pending_title = title; pending_state = state }

let record_string (r : PS.record) =
  Printf.sprintf "%s|%s|%s|%s|%s|%s" r.state
    (Option.value r.id ~default:"-")
    (Option.value r.kind ~default:"-")
    (Option.value r.app ~default:"-")
    (Option.value r.title ~default:"-")
    (Option.value r.message ~default:"-")

let () =
  (* --- program-status: blocked root + own record --- *)
  let sent = ref [] in
  let reports = ref [] in
  let deliver record =
    reports := record :: !reports;
    true
  in
  sent := PS.sync ~sent:!sent [] deliver;
  check "initial idle"
    (List.map record_string (List.rev !reports)
    = [ "idle|-|-|opencode|-|-" ]);
  reports := [];
  sent :=
    PS.sync ~sent:!sent
      [
        pending "ses_a" ~title:"Fix\nbuild"
          (PS.Blocked (PS.Permission, Some "Allow bash?"));
      ]
      deliver;
  check "blocked root and record"
    (List.map record_string (List.rev !reports)
    = [
        "blocked|-|permission|opencode|Fix build|Allow bash?";
        "blocked|ses_a|permission|opencode|Fix build|Allow bash?";
      ]);
  (* --- summarize several, clear resolved --- *)
  let sent = ref [] in
  let reports = ref [] in
  let deliver record =
    reports := record :: !reports;
    true
  in
  sent :=
    PS.sync ~sent:!sent
      [
        pending "ses_a" (PS.Blocked (PS.Permission, Some "Allow bash?"));
        pending "ses_b" (PS.Blocked (PS.Question, Some "Pick one"));
        pending "ses_c" PS.Working;
      ]
      deliver;
  check "root summary blocked"
    (record_string (List.hd (List.rev !reports))
    = "blocked|-|-|opencode|-|2 sessions need input");
  reports := [];
  sent := PS.sync ~sent:!sent [ pending "ses_c" PS.Working ] deliver;
  check "clear resolved then working root"
    (List.map record_string (List.rev !reports)
    = [
        "clear|ses_a|-|-|-|-";
        "clear|ses_b|-|-|-|-";
        "working|-|-|opencode|-|-";
      ]);
  reports := [];
  sent := PS.clear_root ~sent:!sent deliver;
  check "cleanup clears root"
    (List.map record_string (List.rev !reports) = [ "clear|-|-|-|-|-" ]);
  (* --- done/error below blocked and working, error before done --- *)
  let done_ = pending "ses_a" ~title:"Build" PS.Done in
  let error = pending "ses_b" ~title:"Lint" PS.Error in
  let busy = pending "ses_c" ~title:"Test" PS.Working in
  let blocked = pending "ses_d" (PS.Blocked (PS.Question, None)) in
  let sent = ref [] in
  let reports = ref [] in
  let deliver record =
    reports := record :: !reports;
    true
  in
  sent := PS.sync ~sent:!sent [ done_; error; busy; blocked ] deliver;
  let first = List.rev !reports in
  check "blocked root first"
    (contains (record_string (List.hd first)) "blocked|-|question");
  check "done record sent"
    (List.mem "done|ses_a|-|opencode|Build|-"
       (List.map record_string first));
  check "error record sent"
    (List.mem "error|ses_b|-|opencode|Lint|-"
       (List.map record_string first));
  reports := [];
  sent := PS.sync ~sent:!sent [ done_; error; busy ] deliver;
  sent := PS.sync ~sent:!sent [ done_; error ] deliver;
  sent := PS.sync ~sent:!sent [ done_ ] deliver;
  sent := PS.sync ~sent:!sent [] deliver;
  check "priority unwind sequence"
    (List.map record_string (List.rev !reports)
    = [
        "clear|ses_d|-|-|-|-";
        "working|-|-|opencode|Test|-";
        "clear|ses_c|-|-|-|-";
        "error|-|-|opencode|Lint|-";
        "clear|ses_b|-|-|-|-";
        "done|-|-|opencode|Build|-";
        "clear|ses_a|-|-|-|-";
        "idle|-|-|opencode|-|-";
      ]);
  (* unchanged sync sends nothing; refused record retries *)
  reports := [];
  sent := PS.sync ~sent:!sent [] deliver;
  check "no resend" (!reports = []);
  let sent =
    PS.sync ~sent:[] [ pending "ses_x" PS.Working ] (fun _ -> false)
  in
  check "refused not remembered" (sent = []);
  (* summaries for several working/error/done *)
  let root_of sessions = snd (List.hd (PS.reports sessions)) in
  check "2 working summary"
    (record_string
       (root_of [ pending "ses_a" PS.Working; pending "ses_b" PS.Working ])
    = "working|-|-|opencode|-|2 sessions working");
  check "2 error summary"
    (record_string
       (root_of [ pending "ses_a" PS.Error; pending "ses_b" PS.Error ])
    = "error|-|-|opencode|-|2 sessions failed");
  check "2 done summary"
    (record_string
       (root_of [ pending "ses_a" PS.Done; pending "ses_b" PS.Done ])
    = "done|-|-|opencode|-|2 sessions done");
  check "same-kind blocked summary keeps kind"
    (record_string
       (root_of
          [
            pending "ses_a" (PS.Blocked (PS.Permission, None));
            pending "ses_b" (PS.Blocked (PS.Permission, None));
          ])
    = "blocked|-|permission|opencode|-|2 sessions need input");
  (* record IDs *)
  let ids =
    [ "ses_a"; "ses_panel_" ^ String.make 36 'f'; "ses with spaces" ]
  in
  let records =
    PS.reports (List.map (fun id -> pending id PS.Working) ids)
  in
  check "record id count" (List.length records = 4);
  check "valid id kept" (List.mem_assoc "ses_a" records);
  check "hashed id shape"
    (List.for_all
       (fun (key, _) ->
         key = ""
         || (String.length key >= 1 && String.length key <= 32
            && String.for_all
                 (fun c ->
                   (c >= 'a' && c <= 'z')
                   || (c >= 'A' && c <= 'Z')
                   || (c >= '0' && c <= '9')
                   || c = '_' || c = '.' || c = '+' || c = '-')
                 key))
       records);
  check "bad id hash stable"
    (PS.record_id "bad id" = "ses_4b2d2ff66c98b2a1");
  (* clip: byte limit, ellipsis, control folding *)
  let title =
    match PS.clip (Some (String.concat "" (List.init 200 (fun _ -> "\xc3\xa9")))) 192 with
    | Some title -> title
    | None -> ""
  in
  check "clip byte limit" (String.length title <= 192);
  check "clip ellipsis" (contains title "\xc3\xa9\xe2\x80\xa6");
  check "clip controls"
    (PS.clip (Some "a\027[31m\n\nb\xc2\xa0 c") 20 = Some "a [31m b c");
  check "clip empty" (PS.clip (Some " \n\t ") 10 = None);
  (* wire encoding (mini/footer.test.ts reports) *)
  check "wire working record"
    (PS.encode
       {
         PS.state = "working";
         id = Some "ses_mini";
         kind = None;
         app = Some "opencode";
         title = None;
         message = None;
       }
    = "\027]7501;state=working:id=ses_mini:app=opencode\027\\");
  check "wire blocked root"
    (contains
       (PS.encode
          (root_of
             [
               pending "ses_mini"
                 (PS.Blocked (PS.Question, Some "Input needs response"));
             ]))
       "state=blocked:kind=question:app=opencode");
  check "wire clear record"
    (PS.encode (PS.clear_record "ses_mini")
    = "\027]7501;state=clear:id=ses_mini\027\\");
  check "wire clear root"
    (PS.encode (PS.clear_record "") = "\027]7501;state=clear\027\\");
  check "wire title cannot forge fields"
    (not
       (contains
          (PS.encode
             {
               PS.state = "done";
               id = None;
               kind = None;
               app = Some "opencode";
               title = Some "x:state=error";
               message = None;
             })
          ":state=error"));
  (* --- pending selection: terminal-results gating --- *)
  let status id ?(attention = None) ?(busy = false) ?(unread = false)
      ?outcome ?(has_jobs = false) () =
    {
      PS.status_id = id;
      status_title = Some "Build";
      attention;
      busy;
      unread;
      outcome;
      has_jobs;
    }
  in
  let select ?(terminal_results = true) ?(focused = Some false)
      ?(viewed = Some "ses_a") statuses =
    PS.pending_of ~terminal_results ~focused ~viewed statuses
    |> List.map (fun (p : PS.pending) ->
           p.session_id
           ^ ":"
           ^
           match p.pending_state with
           | PS.Done -> "done"
           | PS.Error -> "error"
           | PS.Working -> "working"
           | PS.Blocked (kind, _) -> "blocked:" ^ PS.kind_to_string kind)
  in
  check "unread succeeded is done when blurred"
    (select [ status "ses_a" ~unread:true ~outcome:"succeeded" () ]
    = [ "ses_a:done" ]);
  check "unread failed is error when blurred"
    (select [ status "ses_a" ~unread:true ~outcome:"failed" () ]
    = [ "ses_a:error" ]);
  check "focused viewed session suppressed"
    (select ~focused:(Some true)
       [ status "ses_a" ~unread:true ~outcome:"succeeded" () ]
    = []);
  check "unknown focus viewed suppressed"
    (select ~focused:None
       [ status "ses_a" ~unread:true ~outcome:"succeeded" () ]
    = []);
  check "background tab reports while focused"
    (select ~focused:(Some true) ~viewed:(Some "ses_b")
       [ status "ses_a" ~unread:true ~outcome:"succeeded" () ]
    = [ "ses_a:done" ]);
  check "experiment off suppresses done"
    (select ~terminal_results:false
       [ status "ses_a" ~unread:true ~outcome:"succeeded" () ]
    = []);
  check "interrupted is not a result"
    (select [ status "ses_a" ~unread:true ~outcome:"interrupted" () ] = []);
  check "read session is not a result"
    (select [ status "ses_a" ~outcome:"succeeded" () ] = []);
  check "job withholds result"
    (select
       [ status "ses_a" ~unread:true ~outcome:"succeeded" ~has_jobs:true () ]
    = []);
  check "busy outranks result"
    (select
       [ status "ses_a" ~busy:true ~unread:true ~outcome:"failed" () ]
    = [ "ses_a:working" ]);
  check "attention outranks busy"
    (select
       [
         status "ses_a" ~attention:(Some PS.Permission) ~busy:true ();
       ]
    = [ "ses_a:blocked:permission" ]);
  (* visited tabs only (session-tabs programSessions) *)
  let visits = ref [] in
  let local ?(tabs_enabled = true) ~tab_ids ~viewed () =
    visits :=
      PS.local_sessions ~tabs_enabled ~tab_ids ~viewed ~previous:!visits;
    !visits
  in
  check "unvisited tabs excluded"
    (local ~tab_ids:[ "a"; "b"; "other" ] ~viewed:None () = []);
  check "viewed joins" (local ~tab_ids:[ "a"; "b"; "other" ] ~viewed:(Some "a") () = [ "a" ]);
  check "visited stays"
    (local ~tab_ids:[ "a"; "b"; "other" ] ~viewed:(Some "b") () = [ "a"; "b" ]);
  check "closed tab drops"
    (local ~tab_ids:[ "b" ] ~viewed:None () = [ "b" ]);
  check "reopened unvisited stays out"
    (local ~tab_ids:[ "a"; "b"; "other" ] ~viewed:None () = [ "b" ]);
  check "tabs off keeps viewed only"
    (local ~tabs_enabled:false ~tab_ids:[ "a"; "b" ] ~viewed:(Some "a") ()
    = [ "a" ]);
  check "home keeps visited open tabs"
    (local ~tab_ids:[ "a"; "b" ] ~viewed:None () = [ "a" ]);
  (* --- stash: flock/watch multi-terminal sync --- *)
  let tmp =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "par211a-%d" (Unix.getpid ()))
  in
  Tui_effects.mkdir_p tmp;
  let state_dir = Filename.concat tmp "state" in
  Tui_effects.mkdir_p state_dir;
  let stash = Filename.concat state_dir "prompt-stash.jsonl" in
  (* push preserves the full prompt (files/mode/pasted) *)
  let prompt =
    Json.Object
      [
        ("text", Json.String "deploy @src/main.ml");
        ( "files",
          Json.Array
            [
              Json.Object
                [
                  ("uri", Json.String "file:///srv/src/main.ml");
                  ( "mention",
                    Json.Object
                      [
                        ("start", Json.Number "7");
                        ("end", Json.Number "19");
                        ("text", Json.String "@src/main.ml");
                      ] );
                  ("name", Json.String "src/main.ml");
                ];
              Json.Object
                [
                  ("uri", Json.String "file:///srv/shot.png");
                  ( "mention",
                    Json.Object
                      [
                        ("start", Json.Number "0");
                        ("end", Json.Number "9");
                        ("text", Json.String "[Image 1]");
                      ] );
                ];
            ] );
        ("agents", Json.Array []);
        ("skills", Json.Array []);
        ("pasted", Json.Array []);
        ("mode", Json.String "shell");
      ]
  in
  let entries = Tui_data.stash_push_prompt ~path:stash ~now_ms:1000. prompt in
  check "push count" (List.length entries = 1);
  let raw =
    match Tui_effects.read_file stash with Some text -> text | None -> ""
  in
  check "push writes pasted (original parse requires it)"
    (contains raw "\"pasted\"");
  check "push keeps mode" (contains raw "\"mode\":\"shell\"");
  check "server file gains server origin field"
    (contains raw "\"server\":\"\"");
  check "mention file has no server field added twice"
    (not (contains raw "\"server\":\"\",\"server\""));
  (* another terminal's entry survives our rewrite intact *)
  let other =
    "{\"prompt\":{\"text\":\"from rust\",\"files\":[{\"uri\":\"file:///x.png\",\"path\":\"/x.png\"}],\"pasted\":[],\"mode\":\"normal\",\"future\":42},\"timestamp\":2000}\n"
  in
  let channel = open_out_gen [ Open_append; Open_binary ] 0o644 stash in
  output_string channel other;
  close_out channel;
  let entries = Tui_data.stash_push ~path:stash ~now_ms:3000. "third" in
  check "three entries" (List.length entries = 3);
  let raw =
    match Tui_effects.read_file stash with Some text -> text | None -> ""
  in
  check "foreign fields preserved" (contains raw "\"future\":42");
  check "foreign file path preserved" (contains raw "\"path\":\"/x.png\"");
  (* pop is LIFO and removes *)
  let popped, entries = Tui_data.stash_pop ~path:stash in
  check "pop newest"
    (match popped with
     | Some entry -> entry.text = "third"
     | None -> false);
  check "pop shrinks" (List.length entries = 2);
  (* remove matches last deep-equal duplicate only *)
  ignore (Tui_data.stash_push ~path:stash ~now_ms:4000. "dup");
  let entries = Tui_data.stash_push ~path:stash ~now_ms:4000. "dup" in
  let dup = List.hd (List.rev entries) in
  let removed, entries = Tui_data.stash_remove_entry ~path:stash dup in
  check "remove one duplicate" (removed <> None);
  check "one duplicate remains"
    (List.length
       (List.filter
          (fun (e : Tui_screens.stash_entry) -> e.text = "dup")
          entries)
    = 1);
  (* remove of an already-gone entry is a no-op *)
  let removed, entries' = Tui_data.stash_remove_entry ~path:stash dup in
  check "second remove takes the other duplicate" (removed <> None);
  let removed, entries'' = Tui_data.stash_remove_entry ~path:stash dup in
  check "gone remove no-op"
    (removed = None && List.length entries'' = List.length entries');
  (* legacy entry without pasted: accepted, normalized on update *)
  let legacy = Filename.concat state_dir "legacy.jsonl" in
  let channel = open_out_bin legacy in
  output_string channel
    "{\"prompt\":{\"text\":\"old\"},\"timestamp\":5}\nnot json\n{\"prompt\":{\"text\":\"bad\",\"pasted\":{}},\"timestamp\":6}\n";
  close_out channel;
  let entries = Tui_data.stash_loaded ~path:legacy in
  check "legacy kept, invalid dropped" (List.length entries = 1);
  let raw =
    match Tui_effects.read_file legacy with Some text -> text | None -> ""
  in
  check "legacy normalized with pasted" (contains raw "\"pasted\":[]");
  (* flock: lock directory naming + meta/heartbeat while held *)
  let locks = Filename.concat state_dir "locks" in
  let lock_dir = Tui_data.flock_lock_path ~dir:locks stash in
  check "lock name is sha1(key).lock"
    (Filename.basename lock_dir
    = Project_id.sha1_hex stash ^ ".lock");
  Tui_data.with_flock ~dir:locks stash (fun () ->
      check "lock dir exists while held" (Sys.file_exists lock_dir);
      check "heartbeat exists"
        (Sys.file_exists (Filename.concat lock_dir "heartbeat"));
      check "meta exists"
        (Sys.file_exists (Filename.concat lock_dir "meta.json")));
  check "lock released" (not (Sys.file_exists lock_dir));
  (* flock: a held lock times out a waiter *)
  let timed_out =
    Tui_data.with_flock ~dir:locks stash (fun () ->
        match
          Tui_data.with_flock ~timeout_ms:150 ~base_delay_ms:20
            ~max_delay_ms:40 ~dir:locks stash (fun () -> ())
        with
        | () -> false
        | exception Failure message ->
            contains message "Timed out waiting for lock:")
  in
  check "waiter times out" timed_out;
  (* flock: stale lock is broken *)
  Tui_effects.mkdir_p lock_dir;
  let old = Unix.gettimeofday () -. 120. in
  Unix.utimes lock_dir old old;
  let broke =
    Tui_data.with_flock ~stale_ms:1000 ~timeout_ms:2000 ~dir:locks stash
      (fun () -> true)
  in
  check "stale lock broken" broke;
  check "stale lock cleaned" (not (Sys.file_exists lock_dir));
  (* flock: release refuses a tampered token *)
  let refused =
    match
      Tui_data.with_flock ~dir:locks stash (fun () ->
          let meta = Filename.concat lock_dir "meta.json" in
          let channel = open_out_bin meta in
          output_string channel "{\"token\":\"someone-else\"}";
          close_out channel)
    with
    | () -> false
    | exception Failure message -> contains message "Refusing to release"
  in
  check "token mismatch refuses release" refused;
  Tui_data.remove_tree lock_dir;
  (* multi-process pushes lose nothing: two writers x 20, cap 50 *)
  let shared = Filename.concat state_dir "shared.jsonl" in
  (match Unix.fork () with
   | 0 ->
       for i = 1 to 20 do
         ignore
           (Tui_data.stash_push ~path:shared
              ~now_ms:(float_of_int (10000 + i))
              ("child-" ^ string_of_int i))
       done;
       exit 0
   | pid ->
       for i = 1 to 20 do
         ignore
           (Tui_data.stash_push ~path:shared
              ~now_ms:(float_of_int (20000 + i))
              ("parent-" ^ string_of_int i))
       done;
       ignore (Unix.waitpid [] pid));
  let entries = Tui_data.load_stash ~path:shared in
  check "concurrent pushes all land" (List.length entries = 40);
  check "concurrent pushes distinct"
    (List.length
       (List.sort_uniq String.compare
          (List.map (fun (e : Tui_screens.stash_entry) -> e.text) entries))
    = 40);
  (* watch poll: external change surfaces, disable switch honored *)
  let watcher = Tui_data.stash_watcher_create ~path:shared in
  check "watch first poll matches current"
    (Tui_data.stash_watch_poll watcher ~current:entries = None);
  ignore (Tui_data.stash_push ~path:shared ~now_ms:30000. "elsewhere");
  (match Tui_data.stash_watch_poll watcher ~current:entries with
   | Some fresh ->
       check "watch sees other terminal push" (List.length fresh = 41)
   | None -> check "watch sees other terminal push" false);
  check "watch quiet when unchanged"
    (Tui_data.stash_watch_poll watcher
       ~current:(Tui_data.load_stash ~path:shared)
    = None);
  check "watch disabled by env"
    (Tui_data.stash_watch_disabled
       ~getenv:(fun name ->
         if name = "OPENCODE_FILEWATCHER_DISABLE" then Some "1" else None)
       ());
  check "watch disabled by legacy env true"
    (Tui_data.stash_watch_disabled
       ~getenv:(fun name ->
         if name = "OPENCODE_DISABLE_FILEWATCHER" then Some "TRUE"
         else None)
       ());
  check "watch enabled by default"
    (not (Tui_data.stash_watch_disabled ~getenv:(fun _ -> None) ()));
  (* --- TUI commands: prompt.stash / pop / list --- *)
  let make_state entries =
    let session = Session.create_new ~title:"Fix" () in
    let tui =
      Tui.create ~model:"test-model" ~provider:"test"
        ~directory:"/tmp/proj" ~color_enabled:false session
    in
    let screens =
      { Tui_screens.default_data with stash_entries = entries }
    in
    Tui_app.create ~width:100 ~height:30 ~screens tui
  in
  let entry text =
    {
      Tui_screens.stash_id = "stash-" ^ text;
      text;
      timestamp_ms = 1000.;
      prompt =
        Json.Object
          [ ("text", Json.String text); ("pasted", Json.Array []) ];
    }
  in
  let state = make_state [] in
  let state =
    { state with input = Tui_input.of_text ~width:80 "draft prompt" }
  in
  let state', action = Tui_app.dispatch_command state "prompt.stash" in
  check "stash command pushes composer"
    (match action with
     | Tui_app.Stash_push entry -> entry.text = "draft prompt"
     | _ -> false);
  check "composer kept until push lands"
    (state'.input.text = "draft prompt");
  let _, action =
    Tui_app.dispatch_command (make_state []) "prompt.stash"
  in
  check "stash disabled with empty composer"
    (action = Tui_app.Continue);
  let _, action =
    Tui_app.dispatch_command (make_state []) "prompt.stash.pop"
  in
  check "pop disabled with empty stash" (action = Tui_app.Continue);
  let _, action =
    Tui_app.dispatch_command
      (make_state [ entry "one" ])
      "prompt.stash.pop"
  in
  check "pop enabled" (action = Tui_app.Stash_pop);
  let state, _ =
    Tui_app.dispatch_command
      (make_state [ entry "one"; entry "two" ])
      "prompt.stash.list"
  in
  check "list opens stash dialog"
    (match state.dialog with
     | Some (Tui_app.Stash, _) -> true
     | _ -> false);
  (* watch update rebuilds the open dialog, disarms a gone delete *)
  let state = { state with stash_to_delete = Some "stash-one" } in
  let state = Tui_app.apply_stash_entries state [ entry "two" ] in
  check "apply entries updates list"
    (List.length state.screens.stash_entries = 1);
  check "apply entries disarms gone delete"
    (state.stash_to_delete = None);
  check "dialog stays open after watch update"
    (match state.dialog with
     | Some (Tui_app.Stash, _) -> true
     | _ -> false);
  (* restore brings back mode/files *)
  let state =
    Tui_app.restore_stash_prompt (make_state [])
      {
        Tui_input.text = "ls -la";
        mode = Tui_input.Shell;
        pasted = [];
        mentions = [];
        files = [];
        raw = None;
      }
  in
  check "restore mode" (state.input.mode = Tui_input.Shell);
  check "restore text" (state.input.text = "ls -la");
  (* palette carries the three commands *)
  check "palette stash commands"
    (List.for_all
       (fun id ->
         List.exists
           (fun (c : Tui_dialog.command) -> c.id = id && c.group = "Prompt")
           Tui_dialog.default_commands)
       [ "prompt.stash"; "prompt.stash.pop"; "prompt.stash.list" ]);
  Tui_data.remove_tree tmp;
  print_endline "par211a ok"

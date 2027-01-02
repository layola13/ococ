let ref_local path description hidden : Reference.source =
  Reference.Local { path; description; hidden }

let ref_git repository branch description hidden : Reference.source =
  Reference.Git { repository; branch; description; hidden }

let ref_show_infos label infos =
  List.iter
    (fun (info : Reference.info) ->
      Printf.printf "%s info %s %s desc=%s hidden=%s src=%s\n" label
        (hex info.name) (hex info.path)
        (match info.description with None -> "-" | Some s -> hex s)
        (match info.hidden with
         | None -> "-"
         | Some b -> string_of_bool b)
        (hex (Json.to_string (Reference.source_to_json info.source))))
    infos;
  p (label ^ " infos-json") (Json.to_string (Reference.infos_to_json infos))

let ref_run () =
  Unix.putenv "OPENCODE_REPO_CLONE_GITHUB_BASE_URL" "";
  p "updated-event" Reference.updated_event;
  let sources =
    [ ("loc", ref_local "/tmp/x" (Some "d") (Some true));
      ("loc2", ref_local "rel" None None);
      ("gh", ref_git "owner/repo" None (Some "g") None);
      ("ghb", ref_git "owner/repo" (Some "feature/x") None (Some false));
      ("badbranch", ref_git "owner/repo" (Some "-x") None None);
      ("emptybranch", ref_git "owner/repo" (Some "") None None);
      ("file", ref_git "file:///tmp/repo" None None None);
      ("junk", ref_git "not a repo" None None None);
      ("host", ref_git "example.com/a/b" (Some "main") None None);
      ("dup", ref_local "/first" None None);
      ("dup", ref_local "/second" None None) ]
  in
  ref_show_infos "list" (Reference.list_of "/repos" sources);
  ref_show_infos "list-empty" (Reference.list_of "/repos" []);
  List.iteri
    (fun i source ->
      p
        (Printf.sprintf "src-json%d" i)
        (Json.to_string (Reference.source_to_json source)))
    [ ref_local "/p" None None;
      ref_local "/p" (Some "") (Some false);
      ref_git "o/r" None None None;
      ref_git "o/r" (Some "b") (Some "d") (Some true) ];
  p "infos-empty" (Json.to_string (Reference.infos_to_json []));
  (* service scenario *)
  let events = ref [] in
  let log s = events := s :: !events in
  let ensure_fail = ref false in
  let ensure (input : Reference.ensure_input) =
    log
      (Printf.sprintf "ensure %s branch=%s refresh=%s remote=%s"
         (hex input.reference.Repository.label)
         (match input.branch with None -> "-" | Some b -> hex b)
         (hex input.refresh)
         (hex input.reference.Repository.remote));
    if !ensure_fail then failwith "ensure boom"
  in
  let publish () = log "publish" in
  let timer = ref None in
  let schedule ms cb =
    log (Printf.sprintf "schedule %d" ms);
    timer := Some cb;
    fun () ->
      log "cancel";
      timer := None
  in
  let service =
    Reference.make_service ~repos:"/repos" ~ensure ~publish ~schedule
  in
  let dump label =
    List.iter (fun e -> Printf.printf "%s ev %s\n" label e)
      (List.rev !events);
    events := [];
    ref_show_infos label (Reference.list service)
  in
  dump "svc-init";
  Reference.transform service (fun editor ->
      editor.Reference.add "loc" (ref_local "/tmp/x" None None));
  dump "svc-local";
  Reference.transform service (fun editor ->
      editor.Reference.add "gh" (ref_git "owner/repo" None None None));
  dump "svc-git";
  Reference.transform service (fun editor ->
      editor.Reference.add "gh" (ref_git "owner/repo" (Some "dev") None None);
      editor.Reference.add "bad" (ref_git "junk" None None None));
  dump "svc-git-branch";
  (* no-op reload: projection unchanged, changes dedupes *)
  Reference.reload service;
  dump "svc-reload-noop";
  (* description-only change: infos_to_json ignores description,
     so changes projection is unchanged *)
  Reference.transform service (fun editor ->
      editor.Reference.add "loc" (ref_local "/tmp/x" (Some "new") None));
  dump "svc-desc-only";
  (* ensure failure is swallowed, publish still runs *)
  ensure_fail := true;
  Reference.transform service (fun editor ->
      editor.Reference.add "gh2" (ref_git "other/repo" None None None));
  dump "svc-ensure-fail";
  ensure_fail := false;
  (* fire the hourly timer *)
  (match !timer with
   | Some cb ->
       timer := None;
       cb ()
   | None -> log "no-timer");
  dump "svc-timer";
  (* remove all git sources: polling cancels *)
  Reference.transform service (fun editor ->
      editor.Reference.remove "gh";
      editor.Reference.remove "gh2";
      editor.Reference.remove "bad");
  dump "svc-remove-git";
  (* scoped transform + dispose *)
  let dispose =
    Reference.transform_scoped service (fun editor ->
        editor.Reference.add "scoped" (ref_git "scoped/repo" None None None))
  in
  dump "svc-scoped";
  dispose ();
  dump "svc-disposed";
  (* editor get/list through a transform *)
  Reference.transform service (fun editor ->
      log
        (Printf.sprintf "editor-list %s"
           (String.concat ","
              (List.map (fun (k, _) -> hex k) (editor.Reference.list ()))));
      log
        (Printf.sprintf "editor-get-loc %b editor-get-nope %b"
           (editor.Reference.get "loc" <> None)
           (editor.Reference.get "nope" <> None)))
  ;
  dump "svc-editor"

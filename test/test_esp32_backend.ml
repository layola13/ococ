open Ocaml_opencode_lib

let hit label cond =
  if not cond then begin
    Printf.eprintf "FAIL: %s\n%!" label;
    exit 1
  end

let text_of = function
  | Message.User m -> m.text
  | Message.Assistant m ->
      m.content
      |> List.filter_map (function
           | Message.Text part -> Some part.text | _ -> None)
      |> String.concat ""
  | _ -> "<?>"

let () =
  let root = Filename.temp_file "esp32-root-" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let store = Session_store.create_store () in
  Session_store.set_cache_limits store ~max_hydrated:2
    ~max_hydrated_bytes:(32 * 1024);
  Esp32_session_file.install store root;
  let session =
    match
      Session_store.create store ~agent:Agent.default_id
        ~model:
          {
            Message.id = "iceman-free";
            providerID = "opencode";
            variant = None;
          }
        ~location:{ Session.directory = root; workspaceID = None }
        ()
    with
    | Ok s -> s
    | Error _ -> assert false
  in
  let sid = Session.id session in
  hit "save creates file"
    (Esp32_session_file.write_session root session
     && Sys.file_exists (Esp32_session_file.session_path root sid));
  (* append a user + assistant turn, save, reload *)
  Session.add_user session "hello esp32";
  Session.add_assistant session "hi there";
  hit "save with history" (Esp32_session_file.write_session root session);
  let loaded =
    match Esp32_session_file.load_session root sid with
    | Some s -> s
    | None -> assert false
  in
  let hist = Session.history loaded in
  hit "history len 2" (List.length hist = 2);
  hit "user text roundtrip" (text_of (List.nth hist 0) = "hello esp32");
  hit "assistant text roundtrip" (text_of (List.nth hist 1) = "hi there");
  hit "model roundtrip"
    (match loaded.Session.model with
     | Some m -> m.providerID = "opencode" && m.id = "iceman-free"
     | None -> false);
  (* metadata-only load carries no history *)
  let meta =
    match Esp32_session_file.load_metadata root sid with
    | Some s -> s
    | None -> assert false
  in
  hit "metadata has no history" (Session.history meta = []);
  (* list finds it, and the filters behave like Session_store.list *)
  let list ?(parent = Session_store.All) ?search ?directory ?project_id
      ?subpath ?archived () =
    Esp32_session_file.list_sessions root ~order:Desc ~parent ~search
      ~directory ~project_id ~subpath ~archived ~limit:10
  in
  let listed = list () in
  hit "list contains session"
    (List.exists (fun s -> Session.id s = sid) listed);
  hit "root filter keeps root session"
    (List.exists (fun s -> Session.id s = sid)
       (list ~parent:Session_store.Root ()));
  hit "parent filter excludes root"
    (not
       (List.exists (fun s -> Session.id s = sid)
          (list ~parent:(Session_store.Parent "ses_nope") ())));
  hit "directory filter matches"
    (List.exists (fun s -> Session.id s = sid)
       (list ~directory:root ()));
  hit "directory filter rejects"
    (not
       (List.exists (fun s -> Session.id s = sid)
          (list ~directory:"/elsewhere" ())));
  hit "project filter matches"
    (List.exists (fun s -> Session.id s = sid)
       (list ~project_id:Session.global_project_id ()));
  hit "search by title (none set -> only empty search matches)"
    (List.exists (fun s -> Session.id s = sid) (list ~search:"" ()));
  hit "archived=false includes unarchived"
    (List.exists (fun s -> Session.id s = sid) (list ~archived:false ()));
  hit "archived=true excludes unarchived"
    (not
       (List.exists (fun s -> Session.id s = sid) (list ~archived:true ())));
  (* message owner *)
  let first =
    match hist with m :: _ -> m | [] -> assert false
  in
  (match Esp32_session_file.find_owner root (Message.id first) with
   | Some (owner, _) -> hit "owner matches" (owner = sid)
   | None -> hit "owner found" false);
  (* remove deletes file *)
  Esp32_session_file.remove_session root sid;
  hit "file gone after remove"
    (not (Sys.file_exists (Esp32_session_file.session_path root sid)));
  (* tmp file never left behind *)
  hit "no tmp left"
    (not (Sys.file_exists (Esp32_session_file.session_path root sid ^ ".tmp")));
  (* save failure is false, not an exception: root is a file *)
  let bad_root = Filename.temp_file "esp32-notdir-" "" in
  (* temp_file created a file; using it as a sessions parent must fail soft *)
  let s2 =
    match Session_store.create store ~agent:Agent.default_id () with
    | Ok s -> s
    | Error _ -> assert false
  in
  (match Esp32_session_file.write_session bad_root s2 with
   | false -> ()
   | true -> hit "write to non-dir must fail soft" false);
  Printf.printf "test_esp32_backend OK\n%!"

(* Phase 74: run / ACP fork instruction seed (phase 73
   residual).

   Session_deep.fork (projector path) seeds the child with
   instruction_fork_seed since phase 73, and both other fork
   paths already port projector repl.fork
   (Session_deep.repl_fork, "for the fork paths that do not go
   through Session_deep.fork (run/mini, ACP)"), but neither
   Run_cmd.fork_session nor Acp.fork_session called
   instruction_fork_seed: the child kept no instruction
   entries and no epoch/initial state, so its first catalog
   save (phase 72 ensure) wrote a fresh current baseline
   instead of the parent's through-the-copied-history state.
   That is a semantic gap, not intentional: the seed itself
   is backend-shared (sqlite_store instruction_fork_seed,
   projector.ts projectFork) and test_provider8/9 pin
   epoch kept/rebased expectations for it.

   Fix: both paths seed after the child row exists -- ACP
   already persists the child first; run/mini ensures the
   child row first (mirroring Session_deep.ensure_forked_row,
   phase 73), then seeds and repl-forks.  Empty-history
   forks seed with copied_seq -1, like Session_deep.fork.
   Run_cmd.resolve_target/execute thread the db through so
   the run --fork path reaches the seed too.  No FK removed,
   no orphan rows fabricated.

     dune build -j 2 test/test_duck_phase74.exe
     _build/default/test/test_duck_phase74.exe *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let location dir =
  { Sqlite_store.project_id = "prj74"; directory = dir; slug = "p74";
    version = "2.5.1"; workspace_id = None; path = None }

let open_db dir =
  match Sqlite_store.open_store (Filename.concat dir "opencode.db") with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let values = [ ("core", Json.Object [ ("a", Json.Number "1") ]) ]

(* Parent with two settled messages, one instruction entry and
   saved instruction values, persisted.  Returns cache, parent,
   parent entries, parent epoch. *)
let setup_parent dir db parent_id with_history =
  ignore (Sqlite_store.upsert_project db ~id:"prj74" ~worktree:dir ());
  let cache = Session_store.create_store () in
  let parent =
    match
      Session_store.create cache ~id:parent_id ~projectID:"prj74"
        ~location:{ Session.directory = dir; workspaceID = None } ()
    with
    | Ok s -> s
    | Error _ -> failwith "parent create"
  in
  if with_history then begin
    ignore
      (Session.add_message parent
         (Message.user ~id:(parent_id ^ "_a") "hello"));
    ignore
      (Session.add_message parent
         (Message.user ~id:(parent_id ^ "_b") "world"))
  end;
  (match Sqlite_store.save_session db ~location:(location dir) parent with
   | Ok _ -> ()
   | Error e -> failwith (Sqlite_store.error_to_string e));
  ignore
    (Sqlite_store.instruction_entry_put db parent_id "core"
       (Some (Json.Object [ ("a", Json.Number "1") ])));
  Sqlite_store.instruction_values_save db parent_id values;
  let parent_entries =
    match Sqlite_store.instruction_entries db parent_id with
    | Ok entries -> entries
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  (cache, parent, parent_entries,
   Sqlite_store.instruction_epoch_start db parent_id)

let check_seeded label db child_id parent_entries parent_epoch =
  check (label ^ ": child session row persisted")
    (Sqlite_store.exists db "session_v2" child_id = Ok true);
  check (label ^ ": instruction entries seeded")
    (Sqlite_store.instruction_entries db child_id = Ok parent_entries);
  check (label ^ ": instruction state seeded (values)")
    (Sqlite_store.instruction_values_load db child_id = values);
  check (label ^ ": instruction epoch preserved")
    (Sqlite_store.instruction_epoch_start db child_id = parent_epoch)

let exercise_run label backend =
  Duck_backend.set_backend (Some backend);
  let dir = temp_dir ("duck74_run_" ^ label) in
  let db = open_db dir in
  let cache, parent, parent_entries, parent_epoch =
    setup_parent dir db "ses74runparent" true
  in
  check (label ^ " run: parent seed material present")
    (parent_entries <> [] && parent_epoch <> None);
  let child = Run_cmd.fork_session ~db cache parent in
  check_seeded (label ^ " run fork") db (Session.id child) parent_entries
    parent_epoch;
  check (label ^ " run fork: copied messages persisted")
    (match
       Sqlite_store.messages db (Session.id child)
         ~order:Session_store.Asc ()
     with
     | Ok msgs -> List.length msgs = 2
     | Error _ -> false);
  (* Empty-history fork still seeds (copied_seq -1, fresh
     baseline epoch 0), like Session_deep.fork. *)
  let cache2, parent2, entries2, _ =
    setup_parent dir db "ses74runempty" false
  in
  let child2 = Run_cmd.fork_session ~db cache2 parent2 in
  check (label ^ " run empty fork: entries seeded")
    (Sqlite_store.instruction_entries db (Session.id child2) = Ok entries2);
  check (label ^ " run empty fork: values seeded, epoch rebased 0")
    (Sqlite_store.instruction_values_load db (Session.id child2) = values
    && Sqlite_store.instruction_epoch_start db (Session.id child2)
       = Some 0);
  (* resolve_target (run --fork) threads the db to the seed. *)
  let options =
    { Run_cmd.default_options with
      session = Some "ses74runparent"; fork = true }
  in
  (match
     Run_cmd.resolve_target ~db cache options ~directory:dir
       ~explicit_model:None
   with
   | Ok target ->
       check_seeded (label ^ " run resolve_target fork") db
         (Session.id target.Run_cmd.session) parent_entries parent_epoch
   | Error _ -> check (label ^ " run resolve_target fork") false);
  Sqlite_store.close db

let exercise_acp label backend =
  Duck_backend.set_backend (Some backend);
  let dir = temp_dir ("duck74_acp_" ^ label) in
  let db = open_db dir in
  let cache, _parent, parent_entries, parent_epoch =
    setup_parent dir db "ses74acpparent" true
  in
  let persist session =
    ignore (Sqlite_store.save_session db ~location:(location dir) session)
  in
  let turn ~session_id:_ ~prompt:_ ~emit:_ =
    Ok (Acp.prompt_response ~terminal:Acp.Succeeded ~finish:"stop" ())
  in
  let server = Acp.create_server ~store:cache ~persist ~db ~turn () in
  let responses =
    Acp.handle_line server
      (Printf.sprintf
         {|{"jsonrpc":"2.0","id":1,"method":"session/fork","params":{"sessionId":"ses74acpparent","cwd":%S,"mcpServers":[]}}|}
         dir)
  in
  let child_id =
    match responses with
    | response :: _ -> (
        match
          Option.bind (Json.find "result" response) (Json.find "sessionId")
        with
        | Some (Json.String id) -> id
        | _ -> failwith "acp fork: no sessionId in result")
    | [] -> failwith "acp fork: no response"
  in
  check (label ^ " acp fork: new child id") (child_id <> "ses74acpparent");
  check_seeded (label ^ " acp fork") db child_id parent_entries parent_epoch;
  Sqlite_store.close db

let () =
  exercise_run "duck" Duck_backend.Duck;
  exercise_run "duck-again" Duck_backend.Duck;
  exercise_acp "duck" Duck_backend.Duck;
  exercise_acp "duck-again" Duck_backend.Duck;
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

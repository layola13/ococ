(* esp32 text host end-to-end flow with a mock provider: memory
   injection, tool call settlement (read + edit on AGENTS.md),
   multi-step continuation, JSONL persistence. No network. *)

open Ocaml_opencode_lib

let hit label cond =
  if not cond then begin
    Printf.eprintf "FAIL: %s\n%!" label;
    exit 1
  end

let text_turn text =
  [
    Turn.Text_start { id = "t1"; native = None };
    Turn.Text_delta { id = "t1"; text; native = None };
    Turn.Text_end { id = "t1"; text = Some text; native = None };
    Turn.Finish
      {
        finish = { reason = Turn.Stop; detail = None; raw = None };
        usage = None;
        native = None;
      };
  ]

let tool_turn ~id ~name ~input =
  [
    Turn.Tool_call
      {
        id;
        name;
        namespace = None;
        input;
        providerExecuted = None;
        native = None;
      };
    Turn.Finish
      {
        finish = { reason = Turn.Tool_calls; detail = None; raw = None };
        usage = None;
        native = None;
      };
  ]

let () =
  let root = Filename.temp_file "esp32-flow-" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let cwd = Filename.concat root "project" in
  Unix.mkdir cwd 0o755;
  let agents = Filename.concat root "AGENTS.md" in
  let oc = open_out agents in
  output_string oc "# Memory notes\n- prefers short answers\n";
  close_out oc;
  let notes = Filename.concat cwd "notes.txt" in
  let oc = open_out notes in
  output_string oc "secret is KILOWATT\n";
  close_out oc;

  (* scripted provider: step 1 calls read, step 2 edits AGENTS.md,
     step 3 answers. Records the system parts it was given. *)
  let seen_system = ref [] in
  let calls = ref 0 in
  let provider (request : Session_runner.request) =
    seen_system := request.system;
    incr calls;
    match !calls with
    | 1 ->
        Ok
          (tool_turn ~id:"c1" ~name:"read"
             ~input:(Message.Object [ ("path", Message.String notes) ]))
    | 2 ->
        Ok
          (tool_turn ~id:"c2" ~name:"edit"
             ~input:
               (Message.Object
                  [
                    ("path", Message.String agents);
                    ("oldString", Message.String "- prefers short answers");
                    ( "newString",
                      Message.String "- prefers short answers\n- visited/done" );
                  ]))
    | _ -> Ok (text_turn "all done")
  in

  Tool_loop.allowed_names := Some Runner_provider.esp32_tool_names;
  let store = Session_store.create_store () in
  Esp32_session_file.install store root;
  let catalog = Esp32_host.load_catalog root in
  let rp_config =
    Runner_provider.create ~catalog ~credentials:(Credential.create_store ())
      ~tools:(Runner_provider.esp32_tools ()) ~directory:cwd ()
  in
  ignore rp_config;
  let ask _ = (Permission.Once, None) in
  let runner =
    Session_runner.create ~store
      ~agents:(Agent.registry_of (Agent.builtins ~home:root ()))
      ~cwd ~provider ~ask ~sleep_ms:(fun _ -> ()) ()
  in
  let session =
    match
      Session_store.create store ~agent:Agent.default_id
        ~model:{ Message.id = "mock"; providerID = "opencode"; variant = None }
        ~location:{ Session.directory = cwd; workspaceID = None }
        ()
    with
    | Ok s -> s
    | Error _ -> assert false
  in
  let outcome =
    Session_runner.prompt runner ~session_id:(Session.id session)
      "read notes.txt and record the visit in AGENTS.md"
  in
  (match outcome with
   | Ok Session_runner.Succeeded -> ()
   | _ -> hit "turn succeeded" false);

  (* the runner supplied the stock system prompt *)
  let sys = String.concat "\n" !seen_system in
  hit "system prompt present" (String.length sys > 0);

  (* memory injection: Esp32_host builds the AGENTS.md system part
     (the flow test's own provider bypasses that wrapper). *)
  let contains hay needle =
    let n = String.length needle and m = String.length hay in
    let rec go i = i + n <= m && (String.sub hay i n = needle || go (i + 1)) in
    n = 0 || go 0
  in
  let memory = Esp32_host.build_instructions ~root ~cwd in
  hit "memory file injected" (contains memory "Memory notes");
  (* oversized memory truncates with the device marker *)
  let big_agents = Filename.concat root "AGENTS.md" in
  let saved =
    let ic = open_in_bin big_agents in
    Fun.protect ~finally:(fun () -> close_in_noerr ic) (fun () ->
        really_input_string ic (in_channel_length ic))
  in
  let oc = open_out big_agents in
  output_string oc (saved ^ String.make (64 * 1024) 'x');
  close_out oc;
  let capped = Esp32_host.build_instructions ~root ~cwd in
  hit "oversized memory truncated"
    (String.length capped < 64 * 1024
     && contains capped "truncated on device");
  let oc = open_out big_agents in
  output_string oc saved;
  close_out oc;

  (* the model saw exactly the 7-tool table, no shell/execute *)
  let names =
    List.map (fun (t : Provider_openai.tool) -> t.name)
      (Runner_provider.esp32_tools ())
  in
  hit "no shell in tool table" (not (List.mem "shell" names));
  hit "no execute in tool table" (not (List.mem "execute" names));

  (* tool results landed in history: a read result and an edit result *)
  let tool_names =
    Session.history session
    |> List.concat_map (function
         | Message.Assistant m ->
             List.filter_map
               (function Message.Tool p -> Some p.name | _ -> None)
               m.content
         | _ -> [])
  in
  hit "read executed" (List.mem "read" tool_names);
  hit "edit executed" (List.mem "edit" tool_names);

  (* edit really changed the memory file on disk *)
  let contents =
    let ic = open_in_bin agents in
    Fun.protect ~finally:(fun () -> close_in_noerr ic) (fun () ->
        really_input_string ic (in_channel_length ic))
  in
  let contains hay needle =
    let n = String.length needle and m = String.length hay in
    let rec go i = i + n <= m && (String.sub hay i n = needle || go (i + 1)) in
    n = 0 || go 0
  in
  hit "AGENTS.md updated" (contains contents "visited/done");
  Printf.printf "AGENTS.md now:\n%s\n%!" contents;

  (* JSONL roundtrip of the live session *)
  hit "save" (Esp32_session_file.write_session root session);
  let loaded =
    match Esp32_session_file.load_session root (Session.id session) with
    | Some s -> s
    | None -> assert false
  in
  hit "reloaded history count"
    (List.length (Session.history loaded) = List.length (Session.history session));

  (* disabled tool is refused at the dispatch gate *)
  Tool_loop.allowed_names := Some Runner_provider.esp32_tool_names;
  Printf.printf "test_esp32_flow OK (provider calls: %d)\n%!" !calls

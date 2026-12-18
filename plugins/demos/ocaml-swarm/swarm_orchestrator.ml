(* Kernel-level swarm orchestration for ococ.
   Wires the local swarm state machine to the real subagent tool:
   a task is dispatched to a real child session and its completion
   is recorded from the background result. *)

type dispatch = {
  task_id : int;
  agent : string;
  session_id : string;
  prompt : string;
}

let dispatch_prompt (t : Swarm_common.task) (s : Swarm_common.state) =
  let board =
    s.Swarm_common.board |> List.rev |> List.filteri (fun i _ -> i < 5) |> List.rev
    |> List.map (fun (p:Swarm_common.post) -> Printf.sprintf "@%s: %s" p.from_ p.text)
    |> String.concat "\n"
  in
  String.concat "\n" [
    "You are a worker in a swarm coordinated by ococ.";
    Printf.sprintf "Swarm task: %s" (Option.value s.Swarm_common.task_title ~default:"");
    Printf.sprintf "Your assignment (#%d): %s" t.id t.title;
    (if board = "" then "" else "Recent board:\n" ^ board);
    "Do the work, then reply with a short report (what changed, files, checks).";
    "Do not touch files outside the assignment.";
  ]

let parse_subagent_result (json : Json.t) =
  match json with
  | Json.Object _ ->
      let session_id = match Json.find "sessionID" json with Some (Json.String s) -> Some s | _ -> None in
      let output = match Json.find "output" json with Some (Json.String s) -> Some s | _ -> None in
      (session_id, output)
  | _ -> (None, None)

(* Called from the tool execute.after hook: if a subagent started or
   finished, record it. The subagent result carries sessionID/status. *)
let observe_subagent (s : Swarm_common.state) (event : Json.t) =
  let tool_name = match Json.find "tool" event with Some (Json.String n) -> n | _ -> "" in
  if tool_name <> "subagent" then s
  else
    let result = Option.value (Json.find "result" event) ~default:Json.Null in
    let session_id, output = parse_subagent_result result in
    match session_id with
    | None -> s
    | Some session_id ->
        let status = match Json.find "status" result with Some (Json.String st) -> st | _ -> "running" in
        let s = Swarm_common.add_post "orchestrator"
              (Printf.sprintf "subagent session %s (%s)" session_id status) s in
        (match output with
         | Some text when Swarm_common.trim text <> "" ->
             Swarm_common.add_evidence "subagent" (Swarm_common.short text 200) s
         | _ -> s)

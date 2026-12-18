open Plugin_sdk
open Swarm_common

let ok_text s = Ok (Json.Object [("output", Json.String s); ("content", Json.String s)])
let err_text s = Error s

let state_path_arg input =
  match Json.find "state_path" input with Some (Json.String s) when String.trim s <> "" -> Some s | _ -> None
let load input = match state_path_arg input with Some p -> load_state_from p | None -> load_state ()
let save input s = match state_path_arg input with Some p -> save_state_to p s | None -> save_state s

let text_input name input = match Json.find name input with Some (Json.String s) -> trim s | _ -> ""
let int_input name input = match Json.find name input with Some (Json.Number n) -> int_of_string_opt n | Some (Json.String n) -> int_of_string_opt (trim n) | _ -> None
let bool_input name input = match Json.find name input with Some (Json.Bool b) -> Some b | _ -> None

let render_status s =
  String.concat "\n"
    (status_lines s @ [""] @ ["Members:"] @ members_lines s @ [""] @ ["Tasks:"] @ tasks_lines s
     @ (if s.knowledge = [] then [] else [""] @ ["Lessons:"] @ knowledge_lines s))

let tool_start input =
  let task = text_input "task" input in
  if task = "" then err_text "task is required"
  else let s = make_swarm task in save input s; ok_text ("swarm started (plan pending)\n" ^ render_status s)

let tool_status input = ok_text (render_status (load input))
let tool_board input = ok_text (String.concat "\n" (board_lines (load input)))
let tool_members input = ok_text (String.concat "\n" (members_lines (load input)))
let tool_tasks input = ok_text (String.concat "\n" (tasks_lines (load input)))
let tool_evidence input = ok_text (String.concat "\n" (evidence_lines (load input)))
let tool_knowledge input = ok_text (String.concat "\n" (knowledge_lines (load input)))
let tool_next input =
  match state_path_arg input with
  | Some p ->
      let s = load_state_from p in
      let s', msgs = next_step s in
      save_state_to p s';
      ok_text (String.concat "\n" msgs ^ "\n" ^ render_status s')
  | None ->
      let msgs = ref [] in
      let s' =
        update_state (fun s ->
          let s', m = next_step s in
          msgs := m;
          s')
      in
      ok_text (String.concat "\n" !msgs ^ "\n" ^ render_status s')

let tool_reset input = save input empty_state; ok_text "swarm reset"

let tool_post input =
  let message = text_input "message" input in
  let from_ = let f = text_input "from" input in if f="" then "agent" else f in
  if message = "" then err_text "message is required"
  else let s = load input |> add_post from_ message in save input s; ok_text "posted"

let tool_kill input =
  let name = normalize_name (text_input "name" input) in
  if name = "" then err_text "name is required" else
  let ok,s = set_status name "killed" "killed by coordinator" (load input) in
  let s = if ok then add_post "coordinator" ("@"^name^" killed") s else s in
  save input s;
  if ok then ok_text ("killed @"^name) else err_text ("member not found: "^name)

let tool_auto input =
  let s = load input in
  match bool_input "enabled" input with
  | None -> err_text "enabled boolean is required"
  | Some enabled -> let s = {s with auto=enabled} in save input s; ok_text ("auto=" ^ string_of_bool enabled)

let tool_add_task input =
  let title = text_input "title" input in
  let owner0 = text_input "owner" input in
  let owner = if owner0="" || owner0="-" then None else Some (normalize_name owner0) in
  if title = "" then err_text "title is required" else
  let s = load input in
  let s, t = add_task title owner s in
  let s = add_post "coordinator" (Printf.sprintf "added #%d%s: %s" t.id (match owner with Some o->" @"^o|None->"") title) s in
  save input s; ok_text (task_summary t)

let tool_assign input =
  let id = match int_input "id" input with Some v -> v | None -> 0 in
  let owner = normalize_name (text_input "owner" input) in
  if id <= 0 || owner = "" then err_text "id and owner are required" else
  let s = load input in
  let ok, s = set_task id (fun t -> {t with owner=Some owner}) s in
  if not ok then err_text ("task not found: " ^ string_of_int id)
  else (save input s; ok_text ("assigned #" ^ string_of_int id ^ " to @" ^ owner))

let tool_done input =
  let id = match int_input "id" input with Some v -> v | None -> 0 in
  let note = text_input "note" input in
  if id <= 0 then err_text "id is required" else
  let s = load input in
  let t0 = get_task id s in
  match t0 with
  | None -> err_text ("task not found: " ^ string_of_int id)
  | Some t0 ->
      let t = { t0 with status="done"; note=(if note="" then "done" else note) } in
      if not (gates_pass s t) then
        err_text ("gates failed:\n" ^ String.concat "\n" (gates_text s t))
      else
        let _, s = set_task id (fun _ -> t) s in
        let s = add_evidence "task_done" (Printf.sprintf "#%d marked done (gates passed)" id) s in
        let s = {s with phase = phase_of s} in
        save input s; ok_text ("task #"^string_of_int id^" done")

let tool_approve input =
  let s,msgs = approve_plan (load input) in
  save input s; ok_text (String.concat "\n" msgs ^ "\n" ^ render_status s)

let tool_lessons input =
  let lesson = text_input "lesson" input in
  let s = load input in
  let s = if s.task_title = None then { s with knowledge = load_project_lessons () } else s in
  if lesson = "" then ok_text (String.concat "\n" (knowledge_lines s))
  else let s = add_knowledge lesson s in save input s; ok_text ("lesson recorded\n" ^ String.concat "\n" (knowledge_lines s))

let tool_report input =
  let id = match int_input "id" input with Some v -> v | None -> 0 in
  let note = text_input "note" input in
  if id <= 0 then err_text "id is required"
  else let ok, s = report_task id note (load input) in
  if not ok then err_text ("task not found or empty note: " ^ string_of_int id)
  else (save input s; ok_text ("reported #" ^ string_of_int id))

let tool_gates input =
  let id = match int_input "id" input with Some v -> v | None -> 0 in
  let s = load input in
  match get_task id s with
  | None -> err_text ("task not found: " ^ string_of_int id)
  | Some t -> ok_text (String.concat "\n" (gates_text s t))

(* /swarm dispatch: the coordinator hands the next task to a real
   subagent child session through the subagent tool. *)
let tool_dispatch input =
  let s = load input in
  let s, task, msgs = dispatch_brief s in
  save input s;
  match task with
  | None -> ok_text (String.concat "\n" msgs)
  | Some t ->
      let agent = Option.value t.owner ~default:"coder" in
      let s_for_prompt = s in
      let prompt = String.concat "\n" [
        "You are a worker in a swarm coordinated by ococ.";
        Printf.sprintf "Swarm task: %s" (Option.value s_for_prompt.task_title ~default:"");
        Printf.sprintf "Your assignment (#%d): %s" t.id t.title;
        "Do the work, then report with the swarm_report tool (id, note) and post a short summary.";
        "Do not touch files outside the assignment.";
      ] in
      ok_text (String.concat "\n" (msgs @ [
        "";
        "Call the subagent tool now with:";
        Printf.sprintf "  agent: %s" agent;
        Printf.sprintf "  description: swarm #%d" t.id;
        "  prompt: |";
      ] @ List.map (fun l -> "    " ^ l) (String.split_on_char '\n' prompt)))

let () =
  serve_server {
    (default_server ~id:"ocaml-swarm") with
    tools = [
      { name="swarm_start"; description="Start/reset a local OCaml swarm for a task"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("task",Json.Object [("type",Json.String "string")])]);("required",Json.Array [Json.String "task"])]); run=(fun ~input ~context:_ -> tool_start input) };
      { name="swarm_status"; description="Show swarm status/members/tasks"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input ~context:_ -> tool_status input) };
      { name="swarm_board"; description="Show swarm board posts"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input ~context:_ -> tool_board input) };
      { name="swarm_members"; description="Show swarm members"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input ~context:_ -> tool_members input) };
      { name="swarm_tasks"; description="Show swarm task queue"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input ~context:_ -> tool_tasks input) };
      { name="swarm_evidence"; description="Show swarm evidence log"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input ~context:_ -> tool_evidence input) };
      { name="swarm_knowledge"; description="Show/grow swarm lessons"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("lesson",Json.Object [("type",Json.String "string")])])]); run=(fun ~input ~context:_ -> tool_lessons input) };
      { name="swarm_next"; description="Advance swarm by one deterministic step (plan gate, assign, gate-check, complete)"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input ~context:_ -> tool_next input) };
      { name="swarm_approve"; description="Approve the swarm plan so work starts"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input ~context:_ -> tool_approve input) };
      { name="swarm_report"; description="Report work on a task (note), required before gates can complete it"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("id",Json.Object [("type",Json.String "integer")]);("note",Json.Object [("type",Json.String "string")])]);("required",Json.Array [Json.String "id"; Json.String "note"])]); run=(fun ~input ~context:_ -> tool_report input) };
      { name="swarm_dispatch"; description="Mark the next swarm task doing and return the subagent brief (agent/description/prompt) to execute it"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input ~context:_ -> tool_dispatch input) };
      { name="swarm_gates"; description="Run local gates for a task"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("id",Json.Object [("type",Json.String "integer")])]);("required",Json.Array [Json.String "id"])]); run=(fun ~input ~context:_ -> tool_gates input) };
      { name="swarm_post"; description="Post a message to swarm board (supports @mentions)"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("message",Json.Object [("type",Json.String "string")]);("from",Json.Object [("type",Json.String "string")])]);("required",Json.Array [Json.String "message"])]); run=(fun ~input ~context:_ -> tool_post input) };
      { name="swarm_add_task"; description="Add a task to swarm queue"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("title",Json.Object [("type",Json.String "string")]);("owner",Json.Object [("type",Json.String "string")])]);("required",Json.Array [Json.String "title"])]); run=(fun ~input ~context:_ -> tool_add_task input) };
      { name="swarm_assign"; description="Assign existing task to member"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("id",Json.Object [("type",Json.String "integer")]);("owner",Json.Object [("type",Json.String "string")])]);("required",Json.Array [Json.String "id"; Json.String "owner"])]); run=(fun ~input ~context:_ -> tool_assign input) };
      { name="swarm_done"; description="Mark task done (runs gates) and record evidence"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("id",Json.Object [("type",Json.String "integer")]);("note",Json.Object [("type",Json.String "string")])]);("required",Json.Array [Json.String "id"])]); run=(fun ~input ~context:_ -> tool_done input) };
      { name="swarm_kill"; description="Mark member as killed"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("name",Json.Object [("type",Json.String "string")])]);("required",Json.Array [Json.String "name"])]); run=(fun ~input ~context:_ -> tool_kill input) };
      { name="swarm_auto"; description="Enable/disable auto step on hooks"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("enabled",Json.Object [("type",Json.String "boolean")])]);("required",Json.Array [Json.String "enabled"])]); run=(fun ~input ~context:_ -> tool_auto input) };
      { name="swarm_reset"; description="Reset swarm state"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input ~context:_ -> tool_reset input) };
    ];
    hooks = [
      { domain="session"; name="prompt"; provider_id=None; run=(fun event ->
          let s' =
            update_state (fun s ->
              if s.auto && s.task_title <> None && s.plan_approved && s.phase <> "done"
              then fst (next_step s)
              else s)
          in
          (* inject the swarm assignment into the prompt when active *)
          match swarm_directive s' with
          | None -> Ok event
          | Some directive ->
              (match Json.find "prompt" event with
               | Some (Json.Object fields) ->
                   let text = match List.assoc_opt "text" fields with Some (Json.String t) -> t | _ -> "" in
                   Ok (Json.Object [
                     ("prompt", Json.Object (("text", Json.String (directive ^ "\n\n" ^ text)) :: List.remove_assoc "text" fields));
                     ("delivery", Option.value (Json.find "delivery" event) ~default:(Json.String "steer"));
                   ])
               | _ -> Ok event)) };
      { domain="tool"; name="execute.before"; provider_id=None; run=(fun event ->
          (* File authority guardrail: block writes outside the scopes of
             running swarm tasks. Read-only and non-file tools pass. *)
          let tool_name = match Json.find "tool" event with Some (Json.String n) -> n | _ -> "" in
          let write_tools = ["edit"; "write"; "patch"] in
          if not (List.mem tool_name write_tools) then Ok event
          else
            let input = Option.value (Json.find "input" event) ~default:Json.Null in
            let path =
              match Json.find "filePath" input with
              | Some (Json.String p) -> Some p
              | _ -> (match Json.find "path" input with Some (Json.String p) -> Some p | _ -> None)
            in
            (match path with
             | None -> Ok event
             | Some path ->
                 let s = load_state () in
                 if scope_authority s path then Ok event
                 else
                   let owners = doing_tasks s |> List.filter (fun t -> t.scope <> []) |> List.map (fun t -> Printf.sprintf "#%d@%s{%s}" t.id (Option.value t.owner ~default:"?") (String.concat "," t.scope)) |> String.concat " " in
                   Error (Printf.sprintf "swarm file authority: %s is outside running task scopes (%s)" path owners))) };
      { domain="tool"; name="execute.after"; provider_id=None; run=(fun event ->
          ignore (update_state (fun s ->
            let s = observe_subagent s event in
            if s.auto && s.task_title <> None && s.plan_approved && s.phase <> "done" then fst (next_step s) else s));
          Ok event) };
    ];
    on_load = (fun _ -> Ok ());
  }

open Swarm_common

let emit json = output_string stdout (Json.to_string json ^ "\n"); flush stdout
let string_field name json = match Json.find name json with Some (Json.String s) -> Some s | _ -> None

let color code s = "\027[" ^ code ^ "m" ^ s ^ "\027[0m"
let dim s = color "2" s
let bold s = color "1" s
let status_color = function "active" -> "1;32" | "waiting" -> "1;33" | "killed" -> "1;31" | "done" -> "1;36" | _ -> "0"

let render (s:state) =
  let header = match s.task_title with
    | None -> dim "swarm: idle | /swarm <task> | /swarm help"
    | Some task ->
        let members = s.members |> List.map (fun (m:member) ->
          color (status_color m.status) ("@"^m.name) ^ dim ("["^(if m.status="" then "?" else String.sub m.status 0 1)^"]")
        ) |> String.concat " " in
        let count st = List.length (List.filter (fun (t:task) -> t.status=st) s.tasks) in
        bold "swarm" ^ dim (" ["^s.phase^"] ") ^ short task 40
        ^ dim (Printf.sprintf " | t:%d/%d/%d " (count "done") (count "doing") (count "todo"))
        ^ members
        ^ dim (" | plan:" ^ (if s.plan_approved then "ok" else "pending"))
        ^ (if s.auto then dim " | auto" else dim " | manual")
  in
  let board =
    if (not s.show_board) || s.board = [] then []
    else
      let board = s.board |> List.rev |> List.filteri (fun i _ -> i < 3) |> List.rev in
      ("  " ^ dim "board:") :: (board |> List.map (fun p -> "  " ^ dim ("@"^p.from_^"> ") ^ short p.text 110))
  in
  let doing =
    match find_doing s with
    | Some t -> ["  " ^ dim "doing: " ^ task_summary t]
    | None -> []
  in
  String.concat "\n" (header :: doing @ board)

let slot_texts_json (s:state) =
  Json.Array [ Json.Object [("placement",Json.String "prepend"); ("path",Json.String "session.composer.top"); ("text",Json.String (render s))] ]

let help_lines = [
  "ocaml-swarm (local gated coordinator)";
  "/swarm <task>                 start swarm (plan needs approval)";
  "/swarm approve               approve plan and start work";
  "/swarm open | close          open/close the swarm side panel";
  "/swarm next                  advance one step (assign/gate/complete)";
  "/swarm dispatch              hand next task to a worker (subagent brief)";
  "/swarm status | members | tasks | board | evidence | lessons";
  "/swarm say @name <msg>       post board message (@mention wakes waiting)";
  "/swarm add <owner|-> <title>  add task";
  "/swarm assign <id> <owner>    assign task";
  "/swarm done <id> [note]       mark task done (runs gates)";
  "/swarm report <id> <note>     report task work (needed before gates pass)";
  "/swarm gates <id>             run gates for task";
  "/swarm kill @name            kill member";
  "/swarm auto on|off            auto advance on hooks";
  "/swarm reset                 clear state";
]

let handle_command input (s:state) =
  let raw = trim (Option.value input ~default:"") in
  let raw = if starts_with ~prefix:"/swarm" raw then strip_prefix "/swarm" raw else raw in
  let save_and_s s msgs = save_state s; (s, msgs) in
  if raw = "" || raw = "help" then (s, help_lines)
  else if raw = "status" then (s, status_lines s @ [""] @ ["Tasks:"] @ tasks_lines s)
  else if raw = "members" then (s, members_lines s)
  else if raw = "tasks" then (s, tasks_lines s)
  else if raw = "board" then let s = {s with show_board = not s.show_board} in save_and_s s [if s.show_board then "swarm board: shown" else "swarm board: hidden"]
  else if raw = "evidence" then (s, evidence_lines s)
  else if raw = "lessons" then
    let s = if s.task_title = None then { s with knowledge = load_project_lessons () } else s in
    (s, knowledge_lines s)
  else if raw = "reset" then save_and_s empty_state ["swarm: reset"]
  else if raw = "approve" then let s, msgs = approve_plan s in save_and_s s msgs
  else if raw = "next" then let s, msgs = next_step s in save_and_s s msgs
  else if raw = "auto on" then save_and_s {s with auto=true} ["swarm: auto mode on"]
  else if raw = "auto off" then save_and_s {s with auto=false} ["swarm: auto mode off"]
  else if starts_with ~prefix:"kill " raw then
    let name = normalize_name (strip_prefix "kill " raw) in
    let ok,s = set_status name "killed" "killed by coordinator" s in
    let s = if ok then add_post "coordinator" ("@"^name^" killed") s else s in
    save_and_s s [if ok then "swarm: killed @"^name else "swarm: member not found: @"^name]
  else if starts_with ~prefix:"say " raw then
    let rest = trim (strip_prefix "say " raw) in
    if rest = "" then (s, ["usage: /swarm say @name <message>"])
    else save_and_s (add_post "you" rest s) ["swarm: posted to board"]
  else if raw = "open" then begin
    emit (Json.Object [ ("type", Json.String "panel_open"); ("name", Json.String "swarm"); ("presentation", Json.String "panel") ]);
    (s, ["swarm panel opened"])
  end
  else if raw = "close" then begin
    emit (Json.Object [ ("type", Json.String "panel_close") ]);
    (s, ["swarm panel closed"])
  end
  else if raw = "dispatch" then
    let s, task, msgs = dispatch_brief s in
    save_state s;
    (match task with
     | None -> (s, msgs)
     | Some t ->
         (s, msgs @ [
           Printf.sprintf "brief for #%d (@%s):" t.id (Option.value t.owner ~default:"coder");
           "  You are a swarm worker. Assignment: " ^ t.title;
           "  Do the work, then call swarm_report (id, note).";
           "  (server tool swarm_dispatch returns the same brief with the subagent call shape.)";
         ]))
  else if starts_with ~prefix:"report " raw then
    let rest = trim (strip_prefix "report " raw) in
    (match split_ws rest with
     | id_s :: note_parts -> (match int_of_string_opt id_s with
         | Some id ->
             let note = String.concat " " note_parts in
             let ok, s = report_task id note s in
             if ok then save_and_s s [Printf.sprintf "swarm: reported #%d" id]
             else (s, ["swarm: task not found or empty note"])
         | None -> (s, ["usage: /swarm report <id> <note>"]))
     | _ -> (s, ["usage: /swarm report <id> <note>"]))
  else if starts_with ~prefix:"gates " raw then
    let id = match int_of_string_opt (trim (strip_prefix "gates " raw)) with Some v -> v | None -> 0 in
    (match get_task id s with
     | None -> (s, ["swarm: task not found"])
     | Some t -> (s, Printf.sprintf "gates for #%d:" id :: gates_text s t))
  else if starts_with ~prefix:"assign " raw then
    let parts = split_ws (strip_prefix "assign " raw) in
    (match parts with
     | [id_s; owner] -> (match int_of_string_opt id_s with
         | Some id -> let ok,s = set_task id (fun t -> {t with owner=Some (normalize_name owner)}) s in
           if ok then save_and_s s [Printf.sprintf "swarm: assigned #%d to @%s" id (normalize_name owner)] else (s, ["swarm: task not found"])
         | None -> (s, ["usage: /swarm assign <id> <owner>"]))
     | _ -> (s, ["usage: /swarm assign <id> <owner>"]))
  else if starts_with ~prefix:"done " raw then
    let rest = trim (strip_prefix "done " raw) in
    let parts = split_ws rest in
    (match parts with
     | id_s :: note_parts -> (match int_of_string_opt id_s with
         | Some id ->
             let note = String.concat " " note_parts in
             (match get_task id s with
              | None -> (s, ["swarm: task not found"])
              | Some t0 ->
                  let t = { t0 with status="done"; note=(if trim note="" then "done" else note) } in
                  if not (gates_pass s t) then (s, Printf.sprintf "swarm: gates failed for #%d:" id :: gates_text s t)
                  else let _, s = set_task id (fun _ -> t) s in
                       let s = add_evidence "task_done" (Printf.sprintf "#%d marked done manually" id) s in
                       let s = {s with phase = phase_of s} in
                       save_and_s s [Printf.sprintf "swarm: task #%d done" id])
         | None -> (s, ["usage: /swarm done <id> [note]"]))
     | _ -> (s, ["usage: /swarm done <id> [note]"]))
  else if starts_with ~prefix:"add " raw then
    let rest = trim (strip_prefix "add " raw) in
    let parts = split_ws rest in
    let owner, title = match parts with
      | [] -> (None, "")
      | first :: more ->
          if first = "-" then (None, String.concat " " more)
          else if more = [] then (None, first)
          else (Some (normalize_name first), String.concat " " more)
    in
    if trim title = "" then (s, ["usage: /swarm add <owner|-> <title>"])
    else let s,t = add_task title owner s in
         let s = add_post "coordinator" (Printf.sprintf "added #%d%s %s" t.id (match owner with Some o->" @"^o|None->"") title) s in
         save_and_s s ["swarm: added " ^ task_summary t]
  else
    let s = make_swarm raw in save_and_s s ["swarm started: " ^ short raw 60; "plan pending: /swarm approve to start"; "or /swarm next to see the plan review"]

(* /swarm open: request the side panel. The plugin keeps answering
   slot_render for session.panel with the full board while open. *)
let panel_lines (s:state) =
  let task = match s.task_title with Some t -> t | None -> "(no task)" in
  [ bold ("Swarm: " ^ short task 60); dim (s.phase ^ " | lanes " ^ string_of_int (List.length (doing_tasks s)) ^ "/" ^ string_of_int s.max_parallel); "" ]
  @ members_lines s
  @ [ ""; bold "Tasks:" ] @ tasks_lines s
  @ [ ""; bold "Evidence:" ] @ evidence_lines s
  @ [ ""; bold "Lessons:" ] @ knowledge_lines s

let panel_text (s:state) = String.concat "\n" (panel_lines s)

let () =
  let st = ref (load_state ()) in
  emit
    (Json.Object [
      ("type", Json.String "ready");
      ("id", Json.String "ocaml-swarm");
      ("commands", Json.Array [ Json.Object [("key",Json.String "swarm");("id",Json.String "swarm");("title",Json.String "Swarm (OCaml)");("description",Json.String "OCaml swarm: roles, tasks, plan gate, board, evidence, hooks/tools");("slash",Json.String "swarm")] ]);
      ("bindings", Json.Array []); ("modes", Json.Array []);
      ("toasts", Json.Array [ Json.Object [("message", Json.String "ocaml-swarm loaded. Try /swarm <task>")] ]);
      ("slots", Json.Array [ Json.String "prepend:session.composer.top" ]);
      ("slotTexts", slot_texts_json !st);
      ("pages", Json.Array []);
    ]);
  let rec loop () =
    match input_line stdin with
    | exception End_of_file -> ()
    | line -> (match Json.parse line with
      | Error _ -> loop ()
      | Ok json -> match string_field "type" json with
        | Some "slot_render" ->
            st := load_state ();
            let name = match Json.find "input" json with Some i -> Option.value (string_field "name" i) ~default:"" | None -> "" in
            let texts =
              if name = "swarm" then
                Json.Array [ Json.Object [("placement",Json.String "prepend"); ("path",Json.String "session.panel"); ("text",Json.String (panel_text !st))] ]
              else slot_texts_json !st
            in
            emit (Json.Object [("type",Json.String "slot_render_result"); ("slotTexts", texts)]);
            loop ()
        | Some "dispatch" ->
            (* reload first so server/tool/hook updates are visible *)
            st := load_state ();
            let st', msgs = handle_command (string_field "input" json) !st in
            st := st';
            emit (Json.Object [("type",Json.String "dispatch_result"); ("toasts", Json.Array (List.map (fun m -> Json.Object [("message",Json.String m)]) msgs)); ("slotTexts", slot_texts_json !st)]);
            loop ()
        | Some "cleanup" -> emit (Json.Object [("type",Json.String "cleanup_result")]); ()
        | _ -> loop ())
  in loop ()

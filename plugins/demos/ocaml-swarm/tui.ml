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
        let todo = List.length (List.filter (fun t -> t.status="todo") s.tasks) in
        let doing = List.length (List.filter (fun t -> t.status="doing") s.tasks) in
        let done_ = List.length (List.filter (fun t -> t.status="done") s.tasks) in
        bold "swarm" ^ dim (" ["^s.phase^"] ") ^ short task 42
        ^ dim (Printf.sprintf " | t:%d/%d/%d " done_ doing todo) ^ members ^ (if s.auto then dim " | auto" else dim " | manual")
  in
  let lines =
    if (not s.show_board) || s.board = [] then []
    else
      let board = s.board |> List.rev |> (fun xs -> if List.length xs <= 4 then List.filteri (fun i _ -> i < 4) xs else List.filteri (fun i _ -> i < 4) xs) |> List.rev in
      ("  " ^ dim "board:") :: (board |> List.map (fun p -> "  " ^ dim ("@"^p.from_^"> ") ^ short p.text 110))
  in
  String.concat "\n" (header :: lines)

let slot_texts_json (s:state) =
  Json.Array [ Json.Object [("placement",Json.String "prepend"); ("path",Json.String "session.composer.top"); ("text",Json.String (render s))] ]

let help_lines = [
  "ocaml-swarm (usable local coordinator)";
  "/swarm <task>                 start/reset swarm";
  "/swarm status                 show status";
  "/swarm members                list members";
  "/swarm tasks                  list tasks";
  "/swarm board                  toggle board panel";
  "/swarm evidence               show evidence";
  "/swarm say @name <msg>        post board message (@mention wakes waiting)";
  "/swarm next                   advance one step (assign or complete)";
  "/swarm add <owner> <title>    add task (owner optional: -)";
  "/swarm assign <id> <owner>    assign task";
  "/swarm done <id> [note]       mark task done";
  "/swarm kill @name             kill member";
  "/swarm auto on|off            toggle auto step on hooks";
  "/swarm reset                  clear state";
]

let parse_add rest =
  let parts = split_ws rest in
  match parts with
  | [] -> (None, "")
  | owner :: more when more <> [] && (owner = "-" || get_member (normalize_name owner) empty_state <> None || true) ->
      (* keep simple: first token is owner if '-' or looks like name token and rest exists *)
      let owner_norm = normalize_name owner in
      if owner = "-" then (None, String.concat " " more)
      else (Some owner_norm, String.concat " " more)
  | _ -> (None, rest)

let handle_command input (s:state) =
  let raw = trim (Option.value input ~default:"") in
  let raw = if starts_with ~prefix:"/swarm" raw then strip_prefix "/swarm" raw else raw in
  if raw = "" || raw = "help" then (s, help_lines)
  else if raw = "status" then (s, status_lines s @ [""] @ ["Tasks:"] @ tasks_lines s)
  else if raw = "members" then (s, members_lines s)
  else if raw = "tasks" then (s, tasks_lines s)
  else if raw = "board" then let s = {s with show_board = not s.show_board} in (save_state s; (s, [if s.show_board then "swarm board: shown" else "swarm board: hidden"]))
  else if raw = "evidence" then (s, evidence_lines s)
  else if raw = "reset" then (save_state empty_state; (empty_state, ["swarm: reset"]))
  else if raw = "next" then let s,msgs = next_step s in (save_state s; (s,msgs))
  else if raw = "auto on" then let s={s with auto=true} in (save_state s; (s,["swarm: auto mode on"]))
  else if raw = "auto off" then let s={s with auto=false} in (save_state s; (s,["swarm: auto mode off"]))
  else if starts_with ~prefix:"kill " raw then
    let name = normalize_name (strip_prefix "kill " raw) in
    let ok,s = set_status name "killed" "killed by coordinator" s in
    let s = if ok then add_post "coordinator" ("@"^name^" killed") s else s in
    save_state s; (s, [if ok then "swarm: killed @"^name else "swarm: member not found: @"^name])
  else if starts_with ~prefix:"say " raw then
    let rest = trim (strip_prefix "say " raw) in
    if rest = "" then (s, ["usage: /swarm say @name <message>"]) else let s = add_post "you" rest s in (save_state s; (s, ["swarm: posted to board"]))
  else if starts_with ~prefix:"assign " raw then
    let parts = split_ws (strip_prefix "assign " raw) in
    (match parts with
     | [id_s; owner] -> (match int_of_string_opt id_s with
         | Some id -> let ok,s = set_task id (fun t -> {t with owner=Some (normalize_name owner)}) s in if ok then (save_state s; (s, [Printf.sprintf "swarm: assigned #%d to @%s" id (normalize_name owner)])) else (s, ["swarm: task not found"])
         | None -> (s, ["usage: /swarm assign <id> <owner>"]))
     | _ -> (s, ["usage: /swarm assign <id> <owner>"]))
  else if starts_with ~prefix:"done " raw then
    let rest = trim (strip_prefix "done " raw) in
    let parts = split_ws rest in
    (match parts with
     | id_s :: note_parts -> (match int_of_string_opt id_s with
         | Some id -> let ok,s = set_task id (fun t -> {t with status="done"; note=(let n=String.concat " " note_parts in if trim n="" then "done" else n)}) s in if ok then let s=add_evidence "task_done" (Printf.sprintf "#%d marked done manually" id) s in let s={s with phase=phase_of_tasks s} in (save_state s; (s,[Printf.sprintf "swarm: task #%d done" id])) else (s,["swarm: task not found"])
         | None -> (s,["usage: /swarm done <id> [note]"]))
     | _ -> (s,["usage: /swarm done <id> [note]"]))
  else if starts_with ~prefix:"add " raw then
    let rest = trim (strip_prefix "add " raw) in
    let owner, title = parse_add rest in
    if trim title = "" then (s, ["usage: /swarm add <owner|-> <title>"])
    else let s,t = add_task title owner s in let s = add_post "coordinator" (Printf.sprintf "added #%d%s %s" t.id (match owner with Some o->" @"^o|None->"") title) s in (save_state s; (s, ["swarm: added " ^ task_summary t]))
  else
    let s = make_swarm raw in save_state s; (s, ["swarm started: " ^ short raw 60; "roles: explorer/coder/reviewer/verifier/monitor"; "use /swarm next or let auto hooks advance"])

let () =
  let st = ref (load_state ()) in
  emit
    (Json.Object [
      ("type", Json.String "ready");
      ("id", Json.String "ocaml-swarm");
      ("commands", Json.Array [ Json.Object [("key",Json.String "swarm");("id",Json.String "swarm");("title",Json.String "Swarm (OCaml)");("description",Json.String "OCaml swarm: roles, tasks, board, evidence, hooks/tools");("slash",Json.String "swarm")] ]);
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
        | Some "slot_render" -> st := load_state (); emit (Json.Object [("type",Json.String "slot_render_result"); ("slotTexts", slot_texts_json !st)]); loop ()
        | Some "dispatch" -> let st', msgs = handle_command (string_field "input" json) !st in st := st'; emit (Json.Object [("type",Json.String "dispatch_result"); ("toasts", Json.Array (List.map (fun m -> Json.Object [("message",Json.String m)]) msgs)); ("slotTexts", slot_texts_json !st)]); loop ()
        | Some "cleanup" -> emit (Json.Object [("type",Json.String "cleanup_result")]); ()
        | _ -> loop ())
  in loop ()

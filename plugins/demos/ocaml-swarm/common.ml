(* Shared swarm core for ocaml-swarm demo plugin.
   Real usable local coordinator: persistent state, tasks, members,
   board, mentions, evidence, deterministic next-step assignment. *)

let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.0)

let string_field name json = match Json.find name json with Some (Json.String s) -> Some s | _ -> None
let int_field name json default = match Json.find name json with
  | Some (Json.Number n) -> (match int_of_string_opt n with Some v->v|None->default)
  | Some (Json.String n) -> (match int_of_string_opt n with Some v->v|None->default)
  | _ -> default
let bool_field name json default = match Json.find name json with Some (Json.Bool b) -> b | _ -> default
let list_field name json = match Json.find name json with Some (Json.Array xs) -> xs | _ -> []

let mkdir_p path =
  let rec loop p = let parent = Filename.dirname p in
    if p = "" || p = parent then () else if Sys.file_exists p then () else (loop parent; try Unix.mkdir p 0o755 with Unix.Unix_error (Unix.EEXIST,_,_) -> ())
  in loop path
let read_file path = try let ic=open_in_bin path in Fun.protect ~finally:(fun()->close_in_noerr ic) (fun()->really_input_string ic (in_channel_length ic)) with _ -> ""
let write_file path content =
  mkdir_p (Filename.dirname path);
  let tmp = path ^ ".tmp" in
  let oc=open_out_bin tmp in Fun.protect ~finally:(fun()->close_out_noerr oc) (fun()->output_string oc content);
  (try Sys.remove path with _ -> ()); Sys.rename tmp path

let state_path () =
  match Sys.getenv_opt "SWARM_STATE_PATH" with
  | Some p when String.trim p <> "" -> p
  | _ -> (match Sys.getenv_opt "HOME" with Some home -> Filename.concat home ".config/opencode/plugin/ocaml-swarm/state.json" | None -> "/tmp/ocaml-swarm-state.json")

type member = { name:string; role:string; status:string; last:string; skills:string list }
type post = { from_:string; mentions:string list; text:string; ts:int }
type evidence = { kind:string; detail:string; ts:int }
type task = { id:int; title:string; owner:string option; status:string; note:string }

type state = {
  task_title:string option;
  phase:string;
  auto:bool;
  show_board:bool;
  next_task_id:int;
  members:member list;
  tasks:task list;
  board:post list;
  evidence:evidence list;
}

let empty_state = { task_title=None; phase="idle"; auto=true; show_board=true; next_task_id=1; members=[]; tasks=[]; board=[]; evidence=[] }

let m_to_json (m:member) = Json.Object [("name",Json.String m.name);("role",Json.String m.role);("status",Json.String m.status);("last",Json.String m.last);("skills",Json.Array (List.map (fun s->Json.String s) m.skills))]
let p_to_json (p:post) = Json.Object [("from",Json.String p.from_);("mentions",Json.Array (List.map (fun s->Json.String s) p.mentions));("text",Json.String p.text);("ts",Json.Number (string_of_int p.ts))]
let e_to_json (e:evidence) = Json.Object [("kind",Json.String e.kind);("detail",Json.String e.detail);("ts",Json.Number (string_of_int e.ts))]
let t_to_json (t:task) = Json.Object [("id",Json.Number (string_of_int t.id));("title",Json.String t.title);("owner",(match t.owner with Some o->Json.String o|None->Json.Null));("status",Json.String t.status);("note",Json.String t.note)]

let state_to_json (s:state) = Json.Object [
  ("task", (match s.task_title with Some t->Json.String t|None->Json.Null));
  ("phase", Json.String s.phase); ("auto", Json.Bool s.auto); ("show_board", Json.Bool s.show_board);
  ("next_task_id", Json.Number (string_of_int s.next_task_id));
  ("members", Json.Array (List.map m_to_json s.members));
  ("tasks", Json.Array (List.map t_to_json s.tasks));
  ("board", Json.Array (List.map p_to_json s.board));
  ("evidence", Json.Array (List.map e_to_json s.evidence));
]

let m_of_json j = { name=Option.value (string_field "name" j) ~default:"worker"; role=Option.value (string_field "role" j) ~default:"worker"; status=Option.value (string_field "status" j) ~default:"waiting"; last=Option.value (string_field "last" j) ~default:""; skills=(match Json.find "skills" j with Some (Json.Array xs)->List.filter_map (function Json.String s->Some s|_->None) xs | _->[]) }
let p_of_json j = { from_=Option.value (string_field "from" j) ~default:"?"; mentions=(match Json.find "mentions" j with Some (Json.Array xs)->List.filter_map (function Json.String s->Some s|_->None) xs | _->[]); text=Option.value (string_field "text" j) ~default:""; ts=int_field "ts" j 0 }
let e_of_json j = { kind=Option.value (string_field "kind" j) ~default:"note"; detail=Option.value (string_field "detail" j) ~default:""; ts=int_field "ts" j 0 }
let t_of_json j = { id=int_field "id" j 0; title=Option.value (string_field "title" j) ~default:""; owner=string_field "owner" j; status=Option.value (string_field "status" j) ~default:"todo"; note=Option.value (string_field "note" j) ~default:"" }
let s_of_json j = {
  task_title=string_field "task" j; phase=Option.value (string_field "phase" j) ~default:"idle";
  auto=bool_field "auto" j true; show_board=bool_field "show_board" j true;
  next_task_id=int_field "next_task_id" j 1;
  members=list_field "members" j |> List.map m_of_json;
  tasks=list_field "tasks" j |> List.map t_of_json;
  board=list_field "board" j |> List.map p_of_json;
  evidence=list_field "evidence" j |> List.map e_of_json;
}

let load_state () = let p=state_path () in if not (Sys.file_exists p) then empty_state else match Json.parse (read_file p) with Ok j -> s_of_json j | Error _ -> empty_state
let load_state_from path = if not (Sys.file_exists path) then empty_state else match Json.parse (read_file path) with Ok j -> s_of_json j | Error _ -> empty_state
let save_state s = write_file (state_path ()) (Json.to_string (state_to_json s))
let save_state_to path s = write_file path (Json.to_string (state_to_json s))

let trim s =
  let is_space = function ' ' | '\n' | '\r' | '\t' -> true | _ -> false in
  let n = String.length s in
  let i = ref 0 in while !i < n && is_space s.[!i] do incr i done;
  let j = ref (n - 1) in while !j >= !i && is_space s.[!j] do decr j done;
  if !j < !i then "" else String.sub s !i (!j - !i + 1)
let starts_with ~prefix s = let lp=String.length prefix and ls=String.length s in ls>=lp && String.sub s 0 lp = prefix
let strip_prefix prefix s = if starts_with ~prefix s then trim (String.sub s (String.length prefix) (String.length s - String.length prefix)) else s
let split_ws s = s |> String.split_on_char ' ' |> List.map trim |> List.filter (( <> ) "")
let mentions_of_text text = split_ws text |> List.filter (fun t -> String.length t > 1 && t.[0]='@') |> List.map (fun t -> String.lowercase_ascii (String.sub t 1 (String.length t - 1)))
let normalize_name n = let n = trim n in let n = if starts_with ~prefix:"@" n then strip_prefix "@" n else n in String.lowercase_ascii n

let get_member name (s:state) = List.find_opt (fun (m:member) -> String.lowercase_ascii m.name = String.lowercase_ascii name) s.members
let set_member name f (s:state) = let found=ref false in let members = s.members |> List.map (fun m -> if String.lowercase_ascii m.name = String.lowercase_ascii name then (found:=true; f m) else m) in (!found,{s with members})
let set_status name status last s = set_member name (fun m -> {m with status; last=(if last="" then m.last else last)}) s
let upsert_member (m:member) (s:state) =
  let found, s = set_member m.name (fun _ -> m) s in
  if found then s else { s with members = s.members @ [m] }

let get_task id (s:state) = List.find_opt (fun (t:task) -> t.id = id) s.tasks
let set_task id f (s:state) = let found=ref false in let tasks=s.tasks |> List.map (fun t -> if t.id=id then (found:=true; f t) else t) in (!found,{s with tasks})

let add_post from_ text (s:state) =
  let post={from_;mentions=mentions_of_text text;text;ts=now_ms()} in
  let s = List.fold_left (fun st n -> match get_member n st with Some m when m.status="waiting" -> snd (set_status n "active" "mentioned on board" st) | _ -> st) s post.mentions in
  let board=(s.board@[post]) |> fun xs -> if List.length xs <= 30 then xs else List.filteri (fun i _ -> i >= List.length xs - 30) xs in
  {s with board}
let add_evidence kind detail (s:state) =
  let ev={kind;detail;ts=now_ms()} in
  let evidence=(s.evidence@[ev]) |> fun xs -> if List.length xs<=50 then xs else List.filteri (fun i _ -> i>=List.length xs-50) xs in
  {s with evidence}

let short s n = if String.length s <= n then s else String.sub s 0 (max 0 (n-1)) ^ "…"
let mk_member name role skills = {name;role;status="waiting";last="ready";skills}

let default_members () = [
  {name="coordinator";role="coordinator";status="active";last="planning";skills=["plan";"delegate"]};
  mk_member "explorer" "scout" ["scan";"facts"];
  mk_member "coder" "worker" ["implement";"tests"];
  mk_member "reviewer" "reviewer" ["correctness";"security"];
  mk_member "verifier" "qa" ["run-checks";"evidence"];
  mk_member "monitor" "monitor" ["watch";"unstick"];
]

let default_tasks_for task_title = [
  ("scan", "Scan codebase and constraints for: " ^ task_title, Some "explorer");
  ("implement", "Implement: " ^ task_title, Some "coder");
  ("review", "Review changes for: " ^ task_title, Some "reviewer");
  ("verify", "Verify/test and record evidence for: " ^ task_title, Some "verifier");
]

let make_swarm task_title =
  let s0 = { empty_state with task_title=Some task_title; phase="planning"; members=default_members (); next_task_id=1 } in
  let s, _ = List.fold_left (fun (st, id) (_kind, title, owner) ->
    let t = {id; title; owner; status="todo"; note=""} in
    ({st with tasks=st.tasks @ [t]; next_task_id=id+1}, id+1)
  ) (s0, 1) (default_tasks_for task_title) in
  s
  |> add_post "coordinator" ("Task received: " ^ task_title)
  |> add_post "coordinator" "@explorer start scan; @coder wait for brief; @reviewer/@verifier on deck"
  |> add_post "monitor" "Monitoring swarm progress."

let add_task title owner (s:state) =
  let t = {id=s.next_task_id; title; owner; status="todo"; note=""} in
  ({s with tasks=s.tasks @ [t]; next_task_id=s.next_task_id+1}, t)

let task_summary (t:task) =
  let owner = match t.owner with Some o -> " @"^o | None -> "" in
  Printf.sprintf "#%d [%s]%s %s" t.id t.status owner t.title

let status_lines (s:state) =
  match s.task_title with
  | None -> ["swarm: idle. Use /swarm <task>"]
  | Some task_title ->
      let todo = List.length (List.filter (fun (t:task) -> t.status="todo") s.tasks) in
      let doing = List.length (List.filter (fun (t:task) -> t.status="doing") s.tasks) in
      let done_ = List.length (List.filter (fun (t:task) -> t.status="done") s.tasks) in
      let active = List.length (List.filter (fun (m:member) -> m.status="active") s.members) in
      let waiting = List.length (List.filter (fun (m:member) -> m.status="waiting") s.members) in
      let killed = List.length (List.filter (fun (m:member) -> m.status="killed") s.members) in
      [ "task: " ^ task_title;
        Printf.sprintf "phase: %s | members=%d active=%d waiting=%d killed=%d" s.phase (List.length s.members) active waiting killed;
        Printf.sprintf "tasks: total=%d todo=%d doing=%d done=%d | board=%d evidence=%d auto=%s"
          (List.length s.tasks) todo doing done_ (List.length s.board) (List.length s.evidence) (if s.auto then "on" else "off") ]

let members_lines s = if s.members=[] then ["swarm: no members"] else s.members |> List.map (fun m -> Printf.sprintf "@%-11s %-11s %-7s %s" m.name ("("^m.role^")") m.status (short m.last 70))
let board_lines s = if s.board=[] then ["(empty board)"] else s.board |> List.rev |> (fun xs -> let xs = if List.length xs>10 then List.filteri (fun i _ -> i<10) xs else xs in List.rev xs) |> List.map (fun p -> Printf.sprintf "@%s: %s" p.from_ p.text)
let evidence_lines s = if s.evidence=[] then ["(no evidence)"] else s.evidence |> List.rev |> (fun xs -> let xs = if List.length xs>10 then List.filteri (fun i _ -> i<10) xs else xs in List.rev xs) |> List.map (fun e -> Printf.sprintf "[%s] %s" e.kind e.detail)
let tasks_lines s = if s.tasks=[] then ["(no tasks)"] else s.tasks |> List.map task_summary

let find_next_todo (s:state) = List.find_opt (fun t -> t.status="todo") s.tasks
let find_doing (s:state) = List.find_opt (fun t -> t.status="doing") s.tasks

let phase_of_tasks s =
  if s.tasks=[] then "idle"
  else if List.for_all (fun t -> t.status="done" || t.status="blocked") s.tasks then "done"
  else match find_doing s with
    | Some t when String.lowercase_ascii (Option.value t.owner ~default:"") = "reviewer" -> "review"
    | Some t when String.lowercase_ascii (Option.value t.owner ~default:"") = "verifier" -> "verify"
    | Some t when String.lowercase_ascii (Option.value t.owner ~default:"") = "explorer" -> "scan"
    | Some _ -> "implement"
    | None -> "planning"

let next_step (s:state) =
  match s.task_title with
  | None -> (s, ["swarm: idle. Use /swarm <task>"])
  | Some _ ->
      (match find_doing s with
       | Some t ->
           (* complete current doing task *)
           let _,s = set_task t.id (fun x -> {x with status="done"; note="completed"}) s in
           let owner = Option.value t.owner ~default:"coordinator" in
           let _,s = set_status owner "waiting" "completed task" s in
           let s = add_evidence "task_done" (Printf.sprintf "#%d done by @%s" t.id owner) s in
           let s = add_post owner (Printf.sprintf "@coordinator completed #%d: %s" t.id t.title) s in
           let s = {s with phase = phase_of_tasks s} in
           if List.for_all (fun x -> x.status="done" || x.status="blocked") s.tasks then
             let _,s = set_status "coordinator" "active" "summarizing" s in
             let s = add_post "coordinator" "@all swarm complete. Evidence recorded." s in
             ({s with phase="done"}, [Printf.sprintf "swarm: completed #%d; swarm done" t.id])
           else (s, [Printf.sprintf "swarm: completed #%d" t.id])
       | None ->
           (match find_next_todo s with
            | None ->
                let s = {s with phase="done"} in (s, ["swarm: no pending tasks"])
            | Some t ->
                let owner = Option.value t.owner ~default:"coder" in
                let _,s = set_task t.id (fun x -> {x with status="doing"; note="in progress"}) s in
                let _,s = set_status owner "active" ("working on #"^string_of_int t.id) s in
                let _,s = set_status "coordinator" "active" "coordinating" s in
                let s = add_post "coordinator" (Printf.sprintf "@%s assigned #%d: %s" owner t.id t.title) s in
                let s = {s with phase = phase_of_tasks s} in
                (s, [Printf.sprintf "swarm: assigned #%d to @%s" t.id owner])))

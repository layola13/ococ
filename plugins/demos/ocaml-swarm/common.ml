(* Shared swarm core for ocaml-swarm (ococ OCaml plugin).
   Local coordinator with persistent state: members, task queue,
   board, mentions, evidence, lessons and a gated next step. *)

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
type task = { id:int; title:string; owner:string option; status:string; note:string; attempts:int; deps:int list; scope:string list; session:string option }

type state = {
  task_title:string option;
  phase:string;
  auto:bool;
  show_board:bool;
  plan_approved:bool;
  next_task_id:int;
  max_parallel:int;
  members:member list;
  tasks:task list;
  board:post list;
  evidence:evidence list;
  knowledge:string list;
}

let empty_state = { task_title=None; phase="idle"; auto=true; show_board=true; plan_approved=false; next_task_id=1; max_parallel=2; members=[]; tasks=[]; board=[]; evidence=[]; knowledge=[] }

let m_to_json (m:member) = Json.Object [("name",Json.String m.name);("role",Json.String m.role);("status",Json.String m.status);("last",Json.String m.last);("skills",Json.Array (List.map (fun s->Json.String s) m.skills))]
let p_to_json (p:post) = Json.Object [("from",Json.String p.from_);("mentions",Json.Array (List.map (fun s->Json.String s) p.mentions));("text",Json.String p.text);("ts",Json.Number (string_of_int p.ts))]
let e_to_json (e:evidence) = Json.Object [("kind",Json.String e.kind);("detail",Json.String e.detail);("ts",Json.Number (string_of_int e.ts))]
let t_to_json (t:task) = Json.Object [("id",Json.Number (string_of_int t.id));("title",Json.String t.title);("owner",(match t.owner with Some o->Json.String o|None->Json.Null));("status",Json.String t.status);("note",Json.String t.note);("attempts",Json.Number (string_of_int t.attempts));("deps",Json.Array (List.map (fun d -> Json.Number (string_of_int d)) t.deps));("scope",Json.Array (List.map (fun p -> Json.String p) t.scope));("session",(match t.session with Some s->Json.String s|None->Json.Null))]

let state_to_json (s:state) = Json.Object [
  ("task", (match s.task_title with Some t->Json.String t|None->Json.Null));
  ("phase", Json.String s.phase); ("auto", Json.Bool s.auto); ("show_board", Json.Bool s.show_board);
  ("plan_approved", Json.Bool s.plan_approved);
  ("next_task_id", Json.Number (string_of_int s.next_task_id));
  ("max_parallel", Json.Number (string_of_int s.max_parallel));
  ("members", Json.Array (List.map m_to_json s.members));
  ("tasks", Json.Array (List.map t_to_json s.tasks));
  ("board", Json.Array (List.map p_to_json s.board));
  ("evidence", Json.Array (List.map e_to_json s.evidence));
  ("knowledge", Json.Array (List.map (fun k -> Json.String k) s.knowledge));
]

let m_of_json j = { name=Option.value (string_field "name" j) ~default:"worker"; role=Option.value (string_field "role" j) ~default:"worker"; status=Option.value (string_field "status" j) ~default:"waiting"; last=Option.value (string_field "last" j) ~default:""; skills=(match Json.find "skills" j with Some (Json.Array xs)->List.filter_map (function Json.String s->Some s|_->None) xs | _->[]) }
let p_of_json j = { from_=Option.value (string_field "from" j) ~default:"?"; mentions=(match Json.find "mentions" j with Some (Json.Array xs)->List.filter_map (function Json.String s->Some s|_->None) xs | _->[]); text=Option.value (string_field "text" j) ~default:""; ts=int_field "ts" j 0 }
let e_of_json j = { kind=Option.value (string_field "kind" j) ~default:"note"; detail=Option.value (string_field "detail" j) ~default:""; ts=int_field "ts" j 0 }
let t_of_json j = { id=int_field "id" j 0; title=Option.value (string_field "title" j) ~default:""; owner=string_field "owner" j; status=Option.value (string_field "status" j) ~default:"todo"; note=Option.value (string_field "note" j) ~default:""; attempts=int_field "attempts" j 0; deps=(match Json.find "deps" j with Some (Json.Array xs) -> List.filter_map (function Json.Number n -> int_of_string_opt n | _ -> None) xs | _ -> []); scope=(match Json.find "scope" j with Some (Json.Array xs) -> List.filter_map (function Json.String p -> Some p | _ -> None) xs | _ -> []); session=string_field "session" j }
let s_of_json j = {
  task_title=string_field "task" j; phase=Option.value (string_field "phase" j) ~default:"idle";
  auto=bool_field "auto" j true; show_board=bool_field "show_board" j true;
  plan_approved=bool_field "plan_approved" j false;
  next_task_id=int_field "next_task_id" j 1;
  max_parallel=int_field "max_parallel" j 2;
  members=list_field "members" j |> List.map m_of_json;
  tasks=list_field "tasks" j |> List.map t_of_json;
  board=list_field "board" j |> List.map p_of_json;
  evidence=list_field "evidence" j |> List.map e_of_json;
  knowledge=(match Json.find "knowledge" j with Some (Json.Array xs)->List.filter_map (function Json.String s->Some s|_->None) xs | _->[]);
}

(* Cross-process safety: state reads/writes take an advisory lock on
   a sibling lock file so concurrent plugin processes never lose an
   update (read-modify-write is serialized). *)
let with_state_lock path f =
  mkdir_p (Filename.dirname path);
  let lock_path = path ^ ".lock" in
  let fd = Unix.openfile lock_path [ Unix.O_CREAT; Unix.O_RDWR ] 0o644 in
  Fun.protect
    ~finally:(fun () -> (try Unix.lockf fd Unix.F_ULOCK 0 with _ -> ()); (try Unix.close fd with _ -> ()))
    (fun () -> Unix.lockf fd Unix.F_LOCK 0; f ())

let load_state () =
  let p = state_path () in
  with_state_lock p (fun () ->
    if not (Sys.file_exists p) then empty_state
    else match Json.parse (read_file p) with Ok j -> s_of_json j | Error _ -> empty_state)

(* Atomic read-modify-write: the whole update runs under one lock,
   so concurrent next/tool/hook processes serialize instead of
   overwriting each other. *)
let update_state f =
  let p = state_path () in
  with_state_lock p (fun () ->
    let s = if not (Sys.file_exists p) then empty_state else match Json.parse (read_file p) with Ok j -> s_of_json j | Error _ -> empty_state in
    let s' = f s in
    write_file p (Json.to_string (state_to_json s'));
    s')
let load_state_from path = if not (Sys.file_exists path) then empty_state else match Json.parse (read_file path) with Ok j -> s_of_json j | Error _ -> empty_state
let save_state s = with_state_lock (state_path ()) (fun () -> write_file (state_path ()) (Json.to_string (state_to_json s)))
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

(* Cross-swarm learning: lessons persist in a project knowledge file
   (JSONL) so later swarms recall them. *)
let project_knowledge_path () =
  match Sys.getenv_opt "SWARM_KNOWLEDGE_PATH" with
  | Some p when String.trim p <> "" -> p
  | _ -> Filename.concat (Filename.dirname (state_path ())) "knowledge.jsonl"

let load_project_lessons () =
  let path = project_knowledge_path () in
  if not (Sys.file_exists path) then []
  else
    read_file path |> String.split_on_char '\n'
    |> List.filter_map (fun line ->
        let line = trim line in
        if line = "" then None
        else match Json.parse line with
          | Ok (Json.Object fields) -> (match List.assoc_opt "lesson" fields with Some (Json.String l) -> Some l | _ -> None)
          | Ok (Json.String l) -> Some l
          | _ -> None)

let append_project_lesson lesson =
  let path = project_knowledge_path () in
  let lesson = trim lesson in
  if lesson <> "" && not (List.mem lesson (load_project_lessons ())) then
    write_file path (read_file path ^ Json.to_string (Json.Object [("lesson", Json.String lesson)]) ^ "\n")

let add_knowledge lesson (s:state) =
  let lesson = trim lesson in
  if lesson = "" || List.mem lesson s.knowledge then s
  else begin
    append_project_lesson lesson;
    { s with knowledge = (s.knowledge @ [lesson]) |> fun xs -> if List.length xs <= 30 then xs else List.filteri (fun i _ -> i >= List.length xs - 30) xs }
  end

let short s n = if String.length s <= n then s else String.sub s 0 (max 0 (n-1)) ^ "…"
let lowercase = String.lowercase_ascii
let contains haystack needle =
  let h=lowercase haystack and n=lowercase needle in
  let lh=String.length h and ln=String.length n in
  let rec go i = if i+ln > lh then false else if String.sub h i ln = n then true else go (i+1) in
  ln = 0 || go 0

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
  ("scan", "Scan codebase and constraints for: " ^ task_title, Some "explorer", []);
  ("implement", "Implement: " ^ task_title, Some "coder", ["src"]);
  ("review", "Review changes for: " ^ task_title, Some "reviewer", []);
  ("verify", "Verify/test and record evidence for: " ^ task_title, Some "verifier", []);
]

let make_swarm task_title =
  let s0 = { empty_state with task_title=Some task_title; phase="plan-review"; members=default_members (); next_task_id=1; knowledge=load_project_lessons () } in
  let s, _ = List.fold_left (fun (st, id) (_kind, title, owner, scope) ->
    let t = {id; title; owner; status="todo"; note=""; attempts=0; deps=(if id <= 1 then [] else [id-1]); scope; session=None} in
    ({st with tasks=st.tasks @ [t]; next_task_id=id+1}, id+1)
  ) (s0, 1) (default_tasks_for task_title) in
  s
  |> add_post "coordinator" ("Task received: " ^ task_title)
  |> add_post "coordinator" "@explorer scan; @coder implement; @reviewer review; @verifier verify"
  |> add_post "monitor" "Monitoring swarm progress."

let add_task ?(deps=[]) ?(scope=[]) title owner (s:state) =
  let t = {id=s.next_task_id; title; owner; status="todo"; note=""; attempts=0; deps; scope; session=None} in
  ({s with tasks=s.tasks @ [t]; next_task_id=s.next_task_id+1}, t)

let task_summary (t:task) =
  let owner = match t.owner with Some o -> " @"^o | None -> "" in
  let scope = match t.scope with [] -> "" | paths -> " {" ^ String.concat "," paths ^ "}" in
  Printf.sprintf "#%d [%s]%s a%d%s%s %s" t.id t.status owner t.attempts scope (match t.session with Some s -> " " ^ short s 12 | None -> "") t.title

let status_lines (s:state) =
  match s.task_title with
  | None -> ["swarm: idle. Use /swarm <task>"]
  | Some task_title ->
      let count f = List.length (List.filter f s.tasks) in
      let todo = count (fun (t:task) -> t.status="todo") in
      let doing = count (fun (t:task) -> t.status="doing") in
      let done_ = count (fun (t:task) -> t.status="done") in
      let blocked = count (fun (t:task) -> t.status="blocked") in
      let active = List.length (List.filter (fun (m:member) -> m.status="active") s.members) in
      let waiting = List.length (List.filter (fun (m:member) -> m.status="waiting") s.members) in
      let killed = List.length (List.filter (fun (m:member) -> m.status="killed") s.members) in
      [ "task: " ^ task_title;
        Printf.sprintf "phase: %s | plan=%s | lanes=%d/%d | members=%d active=%d waiting=%d killed=%d" s.phase (if s.plan_approved then "approved" else "pending") (List.length (List.filter (fun (t:task) -> t.status="doing") s.tasks)) s.max_parallel (List.length s.members) active waiting killed;
        Printf.sprintf "tasks: total=%d todo=%d doing=%d done=%d blocked=%d | board=%d evidence=%d knowledge=%d auto=%s"
          (List.length s.tasks) todo doing done_ blocked (List.length s.board) (List.length s.evidence) (List.length s.knowledge) (if s.auto then "on" else "off") ]

let members_lines s = if s.members=[] then ["swarm: no members"] else s.members |> List.map (fun m -> Printf.sprintf "@%-11s %-11s %-7s %s" m.name ("("^m.role^")") m.status (short m.last 70))
let board_lines s = if s.board=[] then ["(empty board)"] else s.board |> List.rev |> (fun xs -> let xs = if List.length xs>10 then List.filteri (fun i _ -> i<10) xs else xs in List.rev xs) |> List.map (fun p -> Printf.sprintf "@%s: %s" p.from_ p.text)
let evidence_lines s = if s.evidence=[] then ["(no evidence)"] else s.evidence |> List.rev |> (fun xs -> let xs = if List.length xs>10 then List.filteri (fun i _ -> i<10) xs else xs in List.rev xs) |> List.map (fun e -> Printf.sprintf "[%s] %s" e.kind e.detail)
let tasks_lines s = if s.tasks=[] then ["(no tasks)"] else s.tasks |> List.map task_summary
let knowledge_lines s = if s.knowledge=[] then ["(no lessons)"] else s.knowledge |> List.map (fun k -> "- " ^ k)

let deps_satisfied (s:state) (t:task) =
  List.for_all (fun d -> match get_task d s with Some dep -> dep.status="done" | None -> true) t.deps

(* Scope conflict: two tasks may run at once only when their file
   scopes are disjoint (swarm scope-binding analogue). Empty scope
   means "no declared files", which never conflicts. *)
let scope_conflicts a b =
  match (a.scope, b.scope) with
  | [], _ | _, [] -> false
  | sa, sb ->
      List.exists
        (fun x -> List.exists (fun y -> x = y || starts_with ~prefix:(x ^ "/") y || starts_with ~prefix:(y ^ "/") x) sb)
        sa

let doing_tasks (s:state) = List.filter (fun (t:task) -> t.status="doing") s.tasks

(* Per-task file authority: a write is allowed when no running task
   declares a scope, or the path falls under one of their scopes. *)
let scope_authority (s:state) (path:string) =
  let scoped = List.filter (fun (t:task) -> t.scope <> []) (doing_tasks s) in
  if scoped = [] then true
  else
    let under prefix =
      path = prefix || starts_with ~prefix:(prefix ^ "/") path
    in
    List.exists (fun t -> List.exists under t.scope) scoped
let can_start (s:state) (t:task) =
  t.status="todo" && deps_satisfied s t
  && List.for_all (fun d -> not (scope_conflicts t d)) (doing_tasks s)

let find_next_todo (s:state) = List.find_opt (fun (t:task) -> can_start s t) s.tasks
let find_doing (s:state) = List.find_opt (fun (t:task) -> t.status="doing") s.tasks

let owner_of (t:task) = lowercase (Option.value t.owner ~default:"")

let phase_of (s:state) =
  if s.task_title = None then "idle"
  else if not s.plan_approved then "plan-review"
  else if s.tasks=[] then "planning"
  else if List.for_all (fun (t:task) -> t.status="done" || t.status="blocked") s.tasks then "done"
  else
    let stage (t:task) = match owner_of t with
      | "reviewer" -> "review"
      | "verifier" -> "verify"
      | "explorer" -> "scan"
      | _ -> "implement"
    in
    match find_doing s with
    | Some t -> stage t
    | None -> (match find_next_todo s with Some t -> stage t | None -> "ready")

(* ---------- gates ---------- *)

(* Deterministic local checks. Honest scope: placeholder and
   secret heuristics, not language-aware SAST. *)
let gate_checks (s:state) (t:task) =
  let text = t.title ^ " " ^ t.note in
  let placeholders = ["TODO"; "FIXME"; "XXX"; "placeholder"] in
  let found_ph = List.filter (fun p -> contains text p) placeholders in
  let secret_markers = ["sk-"; "AKIA"; "ghp_"; "-----BEGIN"; "xoxb-"] in
  let found_secret = List.filter (fun p -> contains text p) secret_markers in
  let missing_deps = List.filter (fun d -> match get_task d s with Some dep -> dep.status <> "done" | None -> false) t.deps in
  [
    ("placeholder_scan", found_ph = [], if found_ph=[] then "no placeholders" else "found: " ^ String.concat "," found_ph);
    ("secret_scan", found_secret = [], if found_secret=[] then "no secrets" else "found: " ^ String.concat "," found_secret);
    ("deps_done", missing_deps = [], if missing_deps=[] then "deps done" else "waiting on " ^ String.concat "," (List.map string_of_int missing_deps));
  ]

let gates_pass (s:state) (t:task) = List.for_all (fun (_, ok, _) -> ok) (gate_checks s t)
let gates_text (s:state) (t:task) =
  gate_checks s t |> List.map (fun (name, ok, detail) -> Printf.sprintf "%s: %s (%s)" name (if ok then "PASS" else "FAIL") detail)

let max_attempts = 3

let note_reported (t:task) =
  let n = trim t.note in
  n <> "" && n <> "in progress" && n <> "dispatched"

let report_task id note (s:state) =
  if trim note = "" then (false, s)
  else
    let ok, s = set_task id (fun t -> { t with note = trim note }) s in
    if ok then
      let t = Option.get (get_task id s) in
      let owner = Option.value t.owner ~default:"coder" in
      let _, s = set_status owner "waiting" "reported, awaiting gate" s in
      let s = add_post owner (Printf.sprintf "@coordinator report #%d: %s" id (trim note)) s in
      (true, s)
    else (false, s)

let approve_plan (s:state) =
  let s = { s with plan_approved = true } in
  let s = add_post "critic" "@coordinator plan approved (scope split looks disjoint; proceed)" s in
  let s = { s with phase = phase_of s } in
  (s, ["swarm: plan approved"])

let next_step (s:state) =
  match s.task_title with
  | None -> (s, ["swarm: idle. Use /swarm <task>"])
  | Some _ ->
      if not s.plan_approved then
        let brief = s.tasks |> List.map (fun t -> Printf.sprintf "#%d %s" t.id t.title) |> String.concat "; " in
        let s = add_post "critic" ("Plan review requested: " ^ short brief 200 ^ ". Approve with /swarm approve or amend tasks first.") s in
        ({s with phase="plan-review"}, ["swarm: plan pending critic approval (/swarm approve)"])
      else begin
        (* 1. settle reported tasks through the gates *)
        let s, settled =
          List.fold_left
            (fun (s, msgs) (t:task) ->
              if t.status <> "doing" || not (note_reported t) then (s, msgs)
              else if gates_pass s t then
                let _, s = set_task t.id (fun x -> { x with status="done"; note=(trim x.note ^ " | gates passed") }) s in
                let owner = Option.value t.owner ~default:"coordinator" in
                let _, s = set_status owner "waiting" "completed task" s in
                let s = add_evidence "task_done" (Printf.sprintf "#%d done by @%s (gates passed)" t.id owner) s in
                let s = add_post owner (Printf.sprintf "@coordinator completed #%d: %s" t.id t.title) s in
                (s, msgs @ [Printf.sprintf "swarm: completed #%d" t.id])
              else
                let failed = gate_checks s t |> List.filter (fun (_,ok,_) -> not ok) |> List.map (fun (n,_,d) -> n^": "^d) |> String.concat "; " in
                let attempts = t.attempts + 1 in
                let s =
                  if attempts >= max_attempts then begin
                    let _, s = set_task t.id (fun x -> { x with status="blocked"; attempts; note=failed }) s in
                    let s = add_post "verifier" (Printf.sprintf "@coordinator #%d blocked after %d attempts: %s" t.id attempts failed) s in
                    add_evidence "gate_block" (Printf.sprintf "#%d blocked: %s" t.id failed) s
                  end
                  else begin
                    let _, s = set_task t.id (fun x -> { x with status="todo"; attempts; note=failed }) s in
                    let owner = Option.value t.owner ~default:"coder" in
                    let _, s = set_status owner "waiting" ("gate failed, attempt " ^ string_of_int attempts) s in
                    let s = add_post "verifier" (Printf.sprintf "@%s gate failed for #%d (%s). Fix and retry." owner t.id failed) s in
                    add_evidence "gate_fail" (Printf.sprintf "#%d attempt %d: %s" t.id attempts failed) s
                  end
                in
                let s = add_knowledge ("gate: " ^ failed) s in
                (s, msgs @ [Printf.sprintf "swarm: gates failed for #%d (attempt %d)" t.id attempts; failed])
            )
            (s, []) s.tasks
        in
        (* 2. fill open lanes (bounded parallel, scope-disjoint) *)
        let s, started =
          let rec fill s msgs =
            let doing = doing_tasks s in
            if List.length doing >= s.max_parallel then (s, msgs)
            else
              match find_next_todo s with
              | None -> (s, msgs)
              | Some t ->
                  let owner = Option.value t.owner ~default:"coder" in
                  let owner_ok = match get_member owner s with Some m -> m.status <> "killed" | None -> false in
                  let owner = if owner_ok then owner else "coder" in
                  let _, s = set_task t.id (fun x -> { x with status="doing"; note="in progress"; owner=Some owner }) s in
                  let _, s = set_status owner "active" ("working on #" ^ string_of_int t.id) s in
                  let _, s = set_status "coordinator" "active" "coordinating" s in
                  let s = add_post "coordinator" (Printf.sprintf "@%s assigned #%d: %s" owner t.id t.title) s in
                  fill s (msgs @ [Printf.sprintf "swarm: assigned #%d to @%s" t.id owner])
          in
          fill s []
        in
        let s = { s with phase = phase_of s } in
        let msgs = settled @ started in
        if msgs = [] then
          (match doing_tasks s with
           | [] -> (s, ["swarm: no pending tasks"])
           | busy ->
               (s, busy |> List.map (fun t -> Printf.sprintf "swarm: #%d still in progress (no report yet)" t.id)))
        else if List.for_all (fun (t:task) -> t.status="done" || t.status="blocked") s.tasks then begin
          let _, s = set_status "coordinator" "active" "summarizing" s in
          let s = add_post "coordinator" "@all swarm complete. Evidence recorded." s in
          ({ s with phase="done" }, msgs)
        end
        else (s, msgs)
      end

(* Kernel integration: the session.prompt hook can prepend the
   active swarm assignment to the user's prompt, so the model works
   on the swarm task in the real session. *)
let swarm_directive (s:state) =
  match s.task_title with
  | None -> None
  | Some task ->
      if (not s.plan_approved) || s.phase = "done" then None
      else
        let target = match find_doing s with Some t -> Some t | None -> find_next_todo s in
        (match target with
         | None -> None
         | Some t ->
             Some
               (String.concat "\n"
                  [
                    "[swarm] Active swarm: " ^ task;
                    Printf.sprintf "Assignment #%d (@%s): %s" t.id (Option.value t.owner ~default:"coder") t.title;
                    "Use the subagent tool for the assignment if appropriate, then report with swarm_report (id, note).";
                  ]))

(* Kernel integration: dispatch_brief turns the next swarm task into
   a real subagent call. It marks the task doing so it is not
   dispatched twice. *)
let dispatch_brief (s:state) =
  match s.task_title with
  | None -> (s, None, ["swarm: idle. Use /swarm <task>"])
  | Some _ ->
      if not s.plan_approved then
        (s, None, ["swarm: plan pending approval (/swarm approve)"])
      else
        (match find_doing s with
         | Some t -> (s, Some t, [Printf.sprintf "swarm: #%d already doing" t.id])
         | None ->
             (match find_next_todo s with
              | None -> (s, None, ["swarm: no pending tasks"])
              | Some t ->
                  let owner = Option.value t.owner ~default:"coder" in
                  let owner_ok = match get_member owner s with Some m -> m.status <> "killed" | None -> false in
                  let owner = if owner_ok then owner else "coder" in
                  let _, s = set_task t.id (fun x -> { x with status="doing"; note="dispatched"; owner=Some owner }) s in
                  let _, s = set_status owner "active" ("working on #" ^ string_of_int t.id) s in
                  let s = add_post "coordinator" (Printf.sprintf "@%s dispatched #%d: %s" owner t.id t.title) s in
                  let t = Option.get (get_task t.id s) in
                  (s, Some t, [Printf.sprintf "swarm: dispatched #%d to @%s" t.id owner])))

(* Kernel integration: observe the real subagent tool settling in the
   tool.execute.after hook and attach its session to the swarm. *)
let observe_subagent (s:state) (event:Json.t) =
  let tool_name = match Json.find "tool" event with Some (Json.String n) -> n | _ -> "" in
  if tool_name <> "subagent" then s
  else
    let output = Option.value (Json.find "output" event) ~default:Json.Null in
    let session_id = match Json.find "sessionID" output with Some (Json.String id) -> Some id | _ -> None in
    match session_id with
    | None -> s
    | Some sid ->
        let target =
          match List.find_opt (fun t -> t.session = None) (doing_tasks s) with
          | Some t -> Some t
          | None -> find_doing s
        in
        (match target with
         | None -> add_evidence "subagent" (Printf.sprintf "child session %s (no task)" sid) s
         | Some t ->
             let _, s = set_task t.id (fun x -> { x with session = Some sid }) s in
             let s = add_post "orchestrator" (Printf.sprintf "#%d running in subagent session %s" t.id sid) s in
             add_evidence "subagent" (Printf.sprintf "#%d child session %s" t.id sid) s)

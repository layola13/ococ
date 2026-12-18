(* ocaml-swarm server plugin (ococ OCaml plugin)
   Exposes swarm tools + hooks. State shared with tui plugin via JSON file. *)

let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.0)

let string_field name json = match Json.find name json with Some (Json.String s) -> Some s | _ -> None
let int_field name json default = match Json.find name json with Some (Json.Number n) -> (match int_of_string_opt n with Some v->v|None->default) | Some (Json.String n) -> (match int_of_string_opt n with Some v->v|None->default) | _ -> default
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

let state_path () = match Sys.getenv_opt "HOME" with Some home -> Filename.concat home ".config/opencode/plugin/ocaml-swarm/state.json" | None -> "/tmp/ocaml-swarm-state.json"

type member = { name:string; role:string; status:string; last:string; skills:string list }
type post = { from_:string; mentions:string list; text:string; ts:int }
type evidence = { kind:string; detail:string; ts:int }
type state = { task:string option; phase:string; members:member list; board:post list; evidence:evidence list; show_board:bool; auto:bool }

let empty_state = { task=None; phase="idle"; members=[]; board=[]; evidence=[]; show_board=true; auto=true }

let m_to_json (m:member) = Json.Object [("name",Json.String m.name);("role",Json.String m.role);("status",Json.String m.status);("last",Json.String m.last);("skills",Json.Array (List.map (fun s->Json.String s) m.skills))]
let p_to_json (p:post) = Json.Object [("from",Json.String p.from_);("mentions",Json.Array (List.map (fun s->Json.String s) p.mentions));("text",Json.String p.text);("ts",Json.Number (string_of_int p.ts))]
let e_to_json (e:evidence) = Json.Object [("kind",Json.String e.kind);("detail",Json.String e.detail);("ts",Json.Number (string_of_int e.ts))]
let state_to_json (s:state) = Json.Object [("task",(match s.task with Some t->Json.String t|None->Json.Null));("phase",Json.String s.phase);("show_board",Json.Bool s.show_board);("auto",Json.Bool s.auto);("members",Json.Array (List.map m_to_json s.members));("board",Json.Array (List.map p_to_json s.board));("evidence",Json.Array (List.map e_to_json s.evidence))]

let m_of_json j = { name=Option.value (string_field "name" j) ~default:"worker"; role=Option.value (string_field "role" j) ~default:"worker"; status=Option.value (string_field "status" j) ~default:"waiting"; last=Option.value (string_field "last" j) ~default:""; skills=(match Json.find "skills" j with Some (Json.Array xs)->List.filter_map (function Json.String s->Some s|_->None) xs | _->[]) }
let p_of_json j = { from_=Option.value (string_field "from" j) ~default:"?"; mentions=(match Json.find "mentions" j with Some (Json.Array xs)->List.filter_map (function Json.String s->Some s|_->None) xs | _->[]); text=Option.value (string_field "text" j) ~default:""; ts=int_field "ts" j 0 }
let e_of_json j = { kind=Option.value (string_field "kind" j) ~default:"note"; detail=Option.value (string_field "detail" j) ~default:""; ts=int_field "ts" j 0 }
let s_of_json j = { task=string_field "task" j; phase=Option.value (string_field "phase" j) ~default:"idle"; show_board=bool_field "show_board" j true; auto=bool_field "auto" j true; members=list_field "members" j |> List.map m_of_json; board=list_field "board" j |> List.map p_of_json; evidence=list_field "evidence" j |> List.map e_of_json }

let load_state () = let p=state_path () in if not (Sys.file_exists p) then empty_state else match Json.parse (read_file p) with Ok j -> s_of_json j | Error _ -> empty_state
let save_state s = write_file (state_path ()) (Json.to_string (state_to_json s))

let trim s =
  let is_space = function ' ' | '\n' | '\r' | '\t' -> true | _ -> false in
  let n = String.length s in
  let i = ref 0 in
  while !i < n && is_space s.[!i] do incr i done;
  let j = ref (n - 1) in
  while !j >= !i && is_space s.[!j] do decr j done;
  if !j < !i then "" else String.sub s !i (!j - !i + 1)
let starts_with ~prefix s = let lp=String.length prefix and ls=String.length s in ls>=lp && String.sub s 0 lp = prefix
let split_ws s = s |> String.split_on_char ' ' |> List.map trim |> List.filter (( <> ) "")
let mentions_of_text text = split_ws text |> List.filter (fun t -> String.length t > 1 && t.[0]='@') |> List.map (fun t -> String.lowercase_ascii (String.sub t 1 (String.length t - 1)))

let get_member name (s:state) = List.find_opt (fun (m:member) -> String.lowercase_ascii m.name = String.lowercase_ascii name) s.members
let set_member name f (s:state) = let found=ref false in let members = s.members |> List.map (fun m -> if String.lowercase_ascii m.name = String.lowercase_ascii name then (found:=true; f m) else m) in (!found,{s with members})
let set_status name status last s = set_member name (fun m -> {m with status; last=(if last="" then m.last else last)}) s
let add_post from_ text (s:state) = let post={from_;mentions=mentions_of_text text;text;ts=now_ms()} in let s = List.fold_left (fun st n -> match get_member n st with Some m when m.status="waiting" -> snd (set_status n "active" "mentioned on board" st) | _ -> st) s post.mentions in let board=(s.board@[post]) |> fun xs -> if List.length xs <= 30 then xs else List.filteri (fun i _ -> i >= List.length xs - 30) xs in {s with board}
let add_evidence kind detail (s:state) = let ev={kind;detail;ts=now_ms()} in let evidence=(s.evidence@[ev]) |> fun xs -> if List.length xs<=40 then xs else List.filteri (fun i _ -> i>=List.length xs-40) xs in {s with evidence}
let short s n = if String.length s <= n then s else String.sub s 0 (max 0 (n-1)) ^ "…"
let mk_member name role skills = {name;role;status="waiting";last="ready";skills}

let make_swarm task = 
  let s = { task=Some task; phase="planning"; show_board=true; auto=true;
    members=[ {name="coordinator";role="coordinator";status="active";last="split task";skills=["plan";"delegate"]};
      mk_member "explorer" "scout" ["scan";"facts"]; mk_member "coder" "worker" ["implement";"tests"];
      mk_member "reviewer" "reviewer" ["correctness";"security"]; mk_member "verifier" "qa" ["run-checks";"evidence"];
      mk_member "monitor" "monitor" ["watch";"unstick"] ]; board=[]; evidence=[] } in
  s |> add_post "coordinator" ("@explorer scan codebase for: "^task)
    |> add_post "coordinator" ("@coder implement: "^task)
    |> add_post "coordinator" "@reviewer review when coder posts diff"
    |> add_post "coordinator" "@verifier run checks and record evidence"
    |> add_post "monitor" "standing by"

let next_step s =
  match s.task with
  | None -> (s, "idle")
  | Some _ ->
      let is n st = match get_member n s with Some m -> m.status=st | None -> false in
      if is "waiting" "explorer" then
        let _,s=set_status "explorer" "active" "scanning" s in
        ( {s with phase="scan"} |> add_post "explorer" "@coordinator scan complete (demo)" |> add_evidence "scan" "explorer reported constraints", "explorer scanning")
      else if is "active" "explorer" then
        let _,s=set_status "explorer" "waiting" "done" s in let _,s=set_status "coder" "active" "implementing" s in
        ({s with phase="implement"} |> add_post "coordinator" "@coder proceed", "coder activated")
      else if is "active" "coder" && not (is "active" "reviewer") then
        let _,s=set_status "coder" "waiting" "diff posted" s in let _,s=set_status "reviewer" "active" "reviewing" s in
        ({s with phase="review"} |> add_post "coder" "@reviewer diff ready (demo)" |> add_evidence "diff" "coder posted diff summary", "review started")
      else if is "active" "reviewer" then
        let _,s=set_status "reviewer" "waiting" "approved" s in let _,s=set_status "verifier" "active" "checking" s in
        ({s with phase="verify"} |> add_post "reviewer" "@verifier LGTM (demo)" |> add_evidence "review" "reviewer approved", "verification started")
      else if is "active" "verifier" then
        let _,s=set_status "verifier" "waiting" "passed" s in let _,s=set_status "coordinator" "active" "summarizing" s in
        ({s with phase="done"} |> add_post "verifier" "@coordinator checks passed (demo)" |> add_post "coordinator" "@all swarm complete (demo)" |> add_evidence "verify" "checks passed", "complete")
      else (s, "no-op")

let status_text s = match s.task with None -> "swarm idle" | Some task -> Printf.sprintf "task=%s phase=%s members=%d board=%d evidence=%d auto=%b" task s.phase (List.length s.members) (List.length s.board) (List.length s.evidence) s.auto
let board_text s = if s.board=[] then "(empty board)" else s.board |> List.rev |> List.map (fun p -> Printf.sprintf "@%s: %s" p.from_ p.text) |> String.concat "\n"
let members_text s = if s.members=[] then "(no members)" else s.members |> List.map (fun m -> Printf.sprintf "@%s (%s) %s - %s" m.name m.role m.status m.last) |> String.concat "\n"
let evidence_text s = if s.evidence=[] then "(no evidence)" else s.evidence |> List.map (fun e -> Printf.sprintf "[%s] %s" e.kind e.detail) |> String.concat "\n"

let ok_text s = Ok (Json.Object [("output", Json.String s); ("content", Json.String s)])
let err_text s = Error s

let tool_start input =
  let task = match Json.find "task" input with Some (Json.String t) -> trim t | _ -> "" in
  if task = "" then err_text "task is required"
  else let s = make_swarm task in save_state s; ok_text ("swarm started: " ^ task)

let tool_status _ = let s = load_state () in ok_text (status_text s ^ "\n" ^ members_text s)
let tool_board _ = let s = load_state () in ok_text (board_text s)
let tool_evidence _ = let s = load_state () in ok_text (evidence_text s)
let tool_next _ = let s = load_state () in let s', msg = next_step s in save_state s'; ok_text ("step: "^msg^"\n"^status_text s')
let tool_reset _ = save_state empty_state; ok_text "swarm reset"
let tool_post input =
  let message = match Json.find "message" input with Some (Json.String t) -> trim t | _ -> "" in
  let from_ = match Json.find "from" input with Some (Json.String t) -> trim t | _ -> "agent" in
  if message = "" then err_text "message is required"
  else let s = load_state () |> add_post from_ message in save_state s; ok_text "posted"
let tool_kill input =
  let name = match Json.find "name" input with Some (Json.String t) -> trim t | _ -> "" in
  let name = if starts_with ~prefix:"@" name then String.sub name 1 (String.length name - 1) else name in
  if name = "" then err_text "name is required" else
  let ok,s = set_status name "killed" "killed" (load_state ()) in
  let s = if ok then add_post "coordinator" ("@"^name^" killed") s else s in save_state s;
  if ok then ok_text ("killed @"^name) else err_text ("member not found: "^name)

let () =
  let open Plugin_sdk in
  serve_server {
    (default_server ~id:"ocaml-swarm") with
    tools = [
      { name="swarm_start"; description="Start a local swarm demo for a task (coordinator+workers+board)"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("task",Json.Object [("type",Json.String "string");("description",Json.String "Task to swarm on")])]);("required",Json.Array [Json.String "task"])]); run=(fun ~input ~context:_ -> tool_start input) };
      { name="swarm_status"; description="Show local swarm status/members"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input:_ ~context:_ -> tool_status ()) };
      { name="swarm_board"; description="Show swarm board posts"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input:_ ~context:_ -> tool_board ()) };
      { name="swarm_evidence"; description="Show swarm evidence log"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input:_ ~context:_ -> tool_evidence ()) };
      { name="swarm_next"; description="Advance swarm demo by one coordination step"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input:_ ~context:_ -> tool_next ()) };
      { name="swarm_post"; description="Post a message to swarm board (use @name mentions)"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("message",Json.Object [("type",Json.String "string")]);("from",Json.Object [("type",Json.String "string")])]);("required",Json.Array [Json.String "message"])]); run=(fun ~input ~context:_ -> tool_post input) };
      { name="swarm_kill"; description="Kill a swarm member by name"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [("name",Json.Object [("type",Json.String "string")])]);("required",Json.Array [Json.String "name"])]); run=(fun ~input ~context:_ -> tool_kill input) };
      { name="swarm_reset"; description="Reset local swarm state"; input=Some (Json.Object [("type",Json.String "object");("properties",Json.Object [])]); run=(fun ~input:_ ~context:_ -> tool_reset ()) };
    ];
    hooks = [
      { domain="session"; name="prompt"; provider_id=None; run=(fun event ->
          let s = load_state () in
          match s.task, s.auto, s.phase with
          | Some _, true, phase when phase <> "done" && phase <> "idle" ->
              let s', _ = next_step s in save_state s'; Ok event
          | _ -> Ok event) };
      { domain="tool"; name="execute.after"; provider_id=None; run=(fun event ->
          let s = load_state () in
          match s.task, s.auto, s.phase with
          | Some _, true, phase when phase <> "done" && phase <> "idle" ->
              let s', _ = next_step s in save_state s'; Ok event
          | _ -> Ok event) };
    ];
    on_load = (fun _ -> Ok ());
  }

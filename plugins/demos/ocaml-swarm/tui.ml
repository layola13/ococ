(* ocaml-swarm: OCaml TUI + server plugin demo for ococ
   Inspired by Antigravity /swarm (coordinator/workers/board/mentions)
   and ZaxbyHub/opencode-swarm (role pipeline + evidence mindset).

   This is a local orchestration/state demo implemented as an OCaml plugin:
   - TUI: /swarm commands + live board view in session composer slot
   - Server hooks: session.prompt/tool.execute.after to auto-advance demo swarm

   No external worker sessions are spawned by this demo plugin.
*)

let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.0)

let emit json =
  output_string stdout (Json.to_string json ^ "\n");
  flush stdout

let string_field name json =
  match Json.find name json with Some (Json.String s) -> Some s | _ -> None

let int_field name json default =
  match Json.find name json with
  | Some (Json.Number n) -> (match int_of_string_opt n with Some v -> v | None -> default)
  | Some (Json.String n) -> (match int_of_string_opt n with Some v -> v | None -> default)
  | _ -> default

let bool_field name json default =
  match Json.find name json with Some (Json.Bool b) -> b | _ -> default

let list_field name json =
  match Json.find name json with Some (Json.Array xs) -> xs | _ -> []

let mkdir_p path =
  let rec loop p =
    let parent = Filename.dirname p in
    if p = "" || p = parent then ()
    else if Sys.file_exists p then ()
    else (loop parent; try Unix.mkdir p 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ())
  in
  loop path

let read_file path =
  try
    let ic = open_in_bin path in
    Fun.protect ~finally:(fun () -> close_in_noerr ic) (fun () ->
      let len = in_channel_length ic in
      really_input_string ic len)
  with _ -> ""

let write_file path content =
  mkdir_p (Filename.dirname path);
  let tmp = path ^ ".tmp" in
  let oc = open_out_bin tmp in
  Fun.protect ~finally:(fun () -> close_out_noerr oc) (fun () -> output_string oc content);
  (try Sys.remove path with _ -> ());
  Sys.rename tmp path

let state_path () =
  match Sys.getenv_opt "HOME" with
  | Some home -> Filename.concat home ".config/opencode/plugin/ocaml-swarm/state.json"
  | None -> "/tmp/ocaml-swarm-state.json"

type member = { name:string; role:string; status:string; last:string; skills:string list }
type post = { from_:string; mentions:string list; text:string; ts:int }
type evidence = { kind:string; detail:string; ts:int }
type state = {
  task:string option;
  phase:string;
  members:member list;
  board:post list;
  evidence:evidence list;
  show_board:bool;
  auto:bool;
}

let empty_state = { task=None; phase="idle"; members=[]; board=[]; evidence=[]; show_board=true; auto=true }

let m_to_json (m:member) = Json.Object [
  ("name", Json.String m.name); ("role", Json.String m.role); ("status", Json.String m.status);
  ("last", Json.String m.last); ("skills", Json.Array (List.map (fun s -> Json.String s) m.skills));
]
let p_to_json (p:post) = Json.Object [
  ("from", Json.String p.from_); ("mentions", Json.Array (List.map (fun s->Json.String s) p.mentions));
  ("text", Json.String p.text); ("ts", Json.Number (string_of_int p.ts));
]
let e_to_json (e:evidence) = Json.Object [
  ("kind", Json.String e.kind); ("detail", Json.String e.detail); ("ts", Json.Number (string_of_int e.ts));
]
let state_to_json (s:state) = Json.Object [
  ("task", match s.task with Some t -> Json.String t | None -> Json.Null);
  ("phase", Json.String s.phase); ("show_board", Json.Bool s.show_board); ("auto", Json.Bool s.auto);
  ("members", Json.Array (List.map m_to_json s.members));
  ("board", Json.Array (List.map p_to_json s.board));
  ("evidence", Json.Array (List.map e_to_json s.evidence));
]

let m_of_json j = {
  name = Option.value (string_field "name" j) ~default:"worker";
  role = Option.value (string_field "role" j) ~default:"worker";
  status = Option.value (string_field "status" j) ~default:"waiting";
  last = Option.value (string_field "last" j) ~default:"";
  skills = (match Json.find "skills" j with Some (Json.Array xs) -> List.filter_map (function Json.String s->Some s|_->None) xs | _ -> []);
}
let p_of_json j = {
  from_ = Option.value (string_field "from" j) ~default:"?";
  mentions = (match Json.find "mentions" j with Some (Json.Array xs) -> List.filter_map (function Json.String s->Some s|_->None) xs | _ -> []);
  text = Option.value (string_field "text" j) ~default:"";
  ts = int_field "ts" j 0;
}
let e_of_json j = { kind=Option.value (string_field "kind" j) ~default:"note"; detail=Option.value (string_field "detail" j) ~default:""; ts=int_field "ts" j 0 }
let s_of_json j = {
  task = string_field "task" j;
  phase = Option.value (string_field "phase" j) ~default:"idle";
  show_board = bool_field "show_board" j true;
  auto = bool_field "auto" j true;
  members = list_field "members" j |> List.map m_of_json;
  board = list_field "board" j |> List.map p_of_json;
  evidence = list_field "evidence" j |> List.map e_of_json;
}

let load_state () =
  let p = state_path () in
  if not (Sys.file_exists p) then empty_state
  else match Json.parse (read_file p) with Ok j -> s_of_json j | Error _ -> empty_state

let save_state s = write_file (state_path ()) (Json.to_string (state_to_json s))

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

let get_member name (s:state) = List.find_opt (fun (m:member) -> String.lowercase_ascii m.name = String.lowercase_ascii name) s.members
let set_member name f (s:state) =
  let found = ref false in
  let members = s.members |> List.map (fun m -> if String.lowercase_ascii m.name = String.lowercase_ascii name then (found:=true; f m) else m) in
  (!found, { s with members })
let set_status name status last s =
  set_member name (fun m -> { m with status; last = if last="" then m.last else last }) s

let add_post from_ text (s:state) =
  let post = { from_; mentions=mentions_of_text text; text; ts=now_ms() } in
  let s = List.fold_left (fun st n -> match get_member n st with Some m when m.status="waiting" -> snd (set_status n "active" "mentioned on board" st) | _ -> st) s post.mentions in
  let board = (s.board @ [post]) |> fun xs -> if List.length xs <= 16 then xs else List.filteri (fun i _ -> i >= List.length xs - 16) xs in
  { s with board }
let add_evidence kind detail (s:state) =
  let ev = { kind; detail; ts=now_ms() } in
  let evidence = (s.evidence @ [ev]) |> fun xs -> if List.length xs <= 20 then xs else List.filteri (fun i _ -> i >= List.length xs - 20) xs in
  { s with evidence }

let color code s = "\027[" ^ code ^ "m" ^ s ^ "\027[0m"
let dim s = color "2" s
let bold s = color "1" s
let status_color = function "active" -> "1;32" | "waiting" -> "1;33" | "killed" -> "1;31" | "done" -> "1;36" | _ -> "0"
let short s n = if String.length s <= n then s else String.sub s 0 (max 0 (n-1)) ^ "…"

let render (s:state) =
  let header = match s.task with
    | None -> dim "swarm: idle | /swarm <task> | /swarm help"
    | Some task ->
        let members = s.members |> List.map (fun (m:member) ->
          color (status_color m.status) ("@"^m.name) ^ dim ("[" ^ (if m.status="" then "?" else String.sub m.status 0 1) ^ "]")
        ) |> String.concat " " in
        bold "swarm" ^ dim (" ["^s.phase^"] ") ^ short task 44 ^ dim " | " ^ members ^ (if s.auto then dim " | auto" else dim " | manual")
  in
  let lines =
    if (not s.show_board) || s.board = [] then []
    else
      let board = s.board |> List.rev |> (fun xs -> if List.length xs <= 4 then xs else List.filteri (fun i _ -> i < 4) xs) |> List.rev in
      ("  " ^ dim "board:") :: (board |> List.map (fun p -> "  " ^ dim ("@"^p.from_^"> ") ^ short p.text 110))
  in
  String.concat "\n" (header :: lines)

let slot_texts_json (s:state) =
  Json.Array [ Json.Object [("placement",Json.String "prepend"); ("path",Json.String "session.composer.top"); ("text",Json.String (render s))] ]

let mk_member name role skills = { name; role; status="waiting"; last="ready"; skills }
let make_swarm task = 
  let s = {
    task=Some task; phase="planning"; show_board=true; auto=true;
    members=[
      { name="coordinator"; role="coordinator"; status="active"; last="split task"; skills=["plan";"delegate"] };
      mk_member "explorer" "scout" ["scan";"facts"];
      mk_member "coder" "worker" ["implement";"tests"];
      mk_member "reviewer" "reviewer" ["correctness";"security"];
      mk_member "verifier" "qa" ["run-checks";"evidence"];
      mk_member "monitor" "monitor" ["watch";"unstick"];
    ];
    board=[]; evidence=[];
  } in
  s
  |> add_post "coordinator" ("@explorer scan codebase and report constraints for: " ^ task)
  |> add_post "coordinator" ("@coder own implementation for: " ^ task ^ " (no unrelated files)")
  |> add_post "coordinator" "@reviewer review diff after @coder posts summary"
  |> add_post "coordinator" "@verifier run checks and post evidence"
  |> add_post "monitor" "@coordinator standing by (wake me if swarm stalls)"

let counts s kind = s.members |> List.filter (fun m -> m.status = kind) |> List.length
let has_member n s = get_member n s <> None
let is_status n st s = match get_member n s with Some m -> m.status = st | None -> false

let status_lines s =
  match s.task with
  | None -> ["swarm: idle. Use /swarm <task>"]
  | Some task ->
      [ "task: " ^ task;
        Printf.sprintf "phase: %s | members=%d active=%d waiting=%d killed=%d" s.phase (List.length s.members) (counts s "active") (counts s "waiting") (counts s "killed");
        Printf.sprintf "board=%d posts | evidence=%d | auto=%s" (List.length s.board) (List.length s.evidence) (if s.auto then "on" else "off") ]

let members_lines s = if s.members=[] then ["swarm: no members"] else s.members |> List.map (fun m -> Printf.sprintf "@%-11s %-11s %-7s %s" m.name ("(" ^ m.role ^ ")") m.status (short m.last 70))
let evidence_lines s = if s.evidence=[] then ["swarm: no evidence yet"] else s.evidence |> List.rev |> (fun xs -> if List.length xs>8 then List.filteri (fun i _ -> i<8) xs else xs) |> List.rev |> List.map (fun e -> Printf.sprintf "[%s] %s" e.kind e.detail)

let normalize_name n = let n = trim n in let n = if starts_with ~prefix:"@" n then strip_prefix "@" n else n in String.lowercase_ascii n

let next_step s =
  match s.task with
  | None -> (s, ["swarm: idle. Use /swarm <task>"])
  | Some _ ->
      if is_status "explorer" "waiting" s then
        let _,s = set_status "explorer" "active" "scanning codebase" s in
        let s = { s with phase="scan" } |> add_post "explorer" "@coordinator scan complete (demo): identified target files + tests" |> add_evidence "scan" "explorer reported codebase constraints" in
        (s, ["swarm: explorer scanning"])
      else if is_status "explorer" "active" s then
        let _,s = set_status "explorer" "waiting" "scan posted" s in
        let _,s = set_status "coder" "active" "implementing task" s in
        let s = { s with phase="implement" } |> add_post "coordinator" "@coder proceed with implementation using explorer findings" in
        (s, ["swarm: coder activated"])
      else if is_status "coder" "active" s && not (is_status "reviewer" "active" s) then
        let _,s = set_status "coder" "waiting" "diff summary posted" s in
        let _,s = set_status "reviewer" "active" "reviewing diff" s in
        let s = { s with phase="review" } |> add_post "coder" "@reviewer diff summary (demo): implemented task + added tests" |> add_evidence "diff" "coder posted diff summary" in
        (s, ["swarm: review started"])
      else if is_status "reviewer" "active" s then
        let _,s = set_status "reviewer" "waiting" "review passed" s in
        let _,s = set_status "verifier" "active" "running checks" s in
        let s = { s with phase="verify" } |> add_post "reviewer" "@verifier LGTM (demo). please run checks" |> add_evidence "review" "reviewer approved (demo)" in
        (s, ["swarm: verification started"])
      else if is_status "verifier" "active" s then
        let _,s = set_status "verifier" "waiting" "checks passed" s in
        let _,s = set_status "coordinator" "active" "summarizing" s in
        let s = { s with phase="done" } |> add_post "verifier" "@coordinator checks passed (demo)" |> add_post "coordinator" "@all swarm complete (demo). Evidence recorded; use /swarm evidence" |> add_evidence "verify" "verifier reported checks passed" in
        (s, ["swarm: complete (demo)"])
      else if has_member "coordinator" s then (s, ["swarm: no pending step (try /swarm say @coder ... or /swarm reset)"])
      else (s, ["swarm: no members"])

let help_lines = [
  "ocaml-swarm (demo)";
  "/swarm <task>             start swarm";
  "/swarm status             show status";
  "/swarm members            list members";
  "/swarm board              toggle board visibility";
  "/swarm evidence           show evidence log";
  "/swarm say @name <msg>    post to board (mentions wake waiting)";
  "/swarm next               advance one step";
  "/swarm auto on|off        auto-advance on prompt/tool hooks";
  "/swarm kill @name         kill member";
  "/swarm reset              clear state";
]

let handle_command input (s:state) =
  let raw = trim (Option.value input ~default:"") in
  let raw = if starts_with ~prefix:"/swarm" raw then strip_prefix "/swarm" raw else raw in
  if raw = "" || raw = "help" then (s, help_lines)
  else if raw = "status" then (s, status_lines s)
  else if raw = "members" then (s, members_lines s)
  else if raw = "evidence" then (s, evidence_lines s)
  else if raw = "board" then let s = { s with show_board = not s.show_board } in (save_state s; (s, [if s.show_board then "swarm board: shown" else "swarm board: hidden"]))
  else if raw = "reset" then let s = empty_state in (save_state s; (s, ["swarm: reset"]))
  else if raw = "next" then let s,msgs = next_step s in (save_state s; (s,msgs))
  else if raw = "auto on" then let s={s with auto=true} in (save_state s; (s,["swarm: auto mode on"]))
  else if raw = "auto off" then let s={s with auto=false} in (save_state s; (s,["swarm: auto mode off"]))
  else if starts_with ~prefix:"kill " raw then
    let name = normalize_name (strip_prefix "kill " raw) in
    let ok,s = set_status name "killed" "killed by coordinator" s in
    let s = if ok then add_post "coordinator" ("@"^name^" removed from swarm") s else s in
    save_state s; (s, [if ok then "swarm: killed @"^name else "swarm: member not found: @"^name])
  else if starts_with ~prefix:"say " raw then
    let rest = trim (strip_prefix "say " raw) in
    if rest = "" then (s, ["usage: /swarm say @name <message>"])
    else let s = add_post "you" rest s in (save_state s; (s, ["swarm: posted to board"]))
  else let s = make_swarm raw in (save_state s; (s, ["swarm started (demo): " ^ short raw 60; "roles: explorer/coder/reviewer/verifier/monitor"; "use /swarm next (or auto mode)"]))

let () =
  let st = ref (load_state ()) in
  emit
    (Json.Object
       [
         ("type", Json.String "ready");
         ("id", Json.String "ocaml-swarm");
         ("commands", Json.Array [
            Json.Object [
              ("key", Json.String "swarm");
              ("id", Json.String "swarm");
              ("title", Json.String "Swarm (OCaml)");
              ("description", Json.String "OCaml swarm plugin: roles, board, evidence, hooks/tools");
              ("slash", Json.String "swarm");
            ]
          ]);
         ("bindings", Json.Array []);
         ("modes", Json.Array []);
         ("toasts", Json.Array [ Json.Object [ ("message", Json.String "ocaml-swarm loaded. Try /swarm <task>") ] ]);
         ("slots", Json.Array [ Json.String "prepend:session.composer.top" ]);
         ("slotTexts", slot_texts_json !st);
         ("pages", Json.Array []);
       ]);
  let rec loop () =
    match input_line stdin with
    | exception End_of_file -> ()
    | line -> (
        match Json.parse line with
        | Error _ -> loop ()
        | Ok json -> (
            match string_field "type" json with
            | Some "slot_render" ->
                st := load_state (); (* pick up server/tool hook updates *)
                emit (Json.Object [ ("type", Json.String "slot_render_result"); ("slotTexts", slot_texts_json !st) ]);
                loop ()
            | Some "dispatch" ->
                let input = string_field "input" json in
                let st', msgs = handle_command input !st in
                st := st';
                emit
                  (Json.Object
                     [
                       ("type", Json.String "dispatch_result");
                       ("toasts", Json.Array (List.map (fun m -> Json.Object [("message", Json.String m)]) msgs));
                       ("slotTexts", slot_texts_json !st);
                     ]);
                loop ()
            | Some "cleanup" ->
                emit (Json.Object [ ("type", Json.String "cleanup_result") ]);
                ()
            | _ -> loop ()))
  in
  loop ()

(* ocaml-swarm: OCaml TUI plugin demo for ococ
   Inspired by Antigravity /swarm (coordinator/workers/board/mentions)
   and ZaxbyHub/opencode-swarm (role-based orchestration concepts).

   Demo/local-state only: no real subagent sessions are spawned.
*)

let ( let* ) = Result.bind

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

type member = {
  name : string;
  role : string;
  status : string; (* active|waiting|killed *)
  last : string;
}

type post = {
  from : string;
  mentions : string list;
  text : string;
  ts : int;
}

type state = {
  task : string option;
  members : member list;
  board : post list;
  show_board : bool;
}

let empty_state = { task = None; members = []; board = []; show_board = true }

let member_to_json (m:member) =
  Json.Object [
    ("name", Json.String m.name);
    ("role", Json.String m.role);
    ("status", Json.String m.status);
    ("last", Json.String m.last);
  ]

let post_to_json (p:post) =
  Json.Object [
    ("from", Json.String p.from);
    ("mentions", Json.Array (List.map (fun s -> Json.String s) p.mentions));
    ("text", Json.String p.text);
    ("ts", Json.Number (string_of_int p.ts));
  ]

let state_to_json (s:state) =
  Json.Object [
    ("task", (match s.task with Some t -> Json.String t | None -> Json.Null));
    ("show_board", Json.Bool s.show_board);
    ("members", Json.Array (List.map member_to_json s.members));
    ("board", Json.Array (List.map post_to_json s.board));
  ]

let member_of_json j =
  {
    name = Option.value (string_field "name" j) ~default:"worker";
    role = Option.value (string_field "role" j) ~default:"worker";
    status = Option.value (string_field "status" j) ~default:"waiting";
    last = Option.value (string_field "last" j) ~default:"";
  }

let post_of_json j =
  {
    from = Option.value (string_field "from" j) ~default:"?";
    mentions = (match Json.find "mentions" j with
      | Some (Json.Array xs) -> List.filter_map (function Json.String s -> Some s | _ -> None) xs
      | _ -> []);
    text = Option.value (string_field "text" j) ~default:"";
    ts = int_field "ts" j 0;
  }

let state_of_json j =
  {
    task = string_field "task" j;
    show_board = bool_field "show_board" j true;
    members = list_field "members" j |> List.map member_of_json;
    board = list_field "board" j |> List.map post_of_json;
  }

let load_state () =
  let p = state_path () in
  if not (Sys.file_exists p) then empty_state
  else match Json.parse (read_file p) with
    | Ok j -> state_of_json j
    | Error _ -> empty_state

let save_state s = write_file (state_path ()) (Json.to_string (state_to_json s))

let trim s =
  let is_space = function ' ' | '\n' | '\r' | '\t' -> true | _ -> false in
  let n = String.length s in
  let i = ref 0 in while !i < n && is_space s.[!i] do incr i done;
  let j = ref (n - 1) in while !j >= !i && is_space s.[!j] do decr j done;
  if !j < !i then "" else String.sub s !i (!j - !i + 1)

let starts_with ~prefix s =
  let lp = String.length prefix and ls = String.length s in
  ls >= lp && String.sub s 0 lp = prefix

let strip_prefix prefix s =
  if starts_with ~prefix s then String.sub s (String.length prefix) (String.length s - String.length prefix) else s

let split_ws s =
  s |> String.split_on_char ' ' |> List.map trim |> List.filter (( <> ) "")

let mentions_of_text text =
  let parts = split_ws text in
  parts
  |> List.filter (fun t -> String.length t > 1 && t.[0] = '@')
  |> List.map (fun t -> String.lowercase_ascii (String.sub t 1 (String.length t - 1)))

let set_member_status name status last (s:state) =
  let found = ref false in
  let members = s.members |> List.map (fun (m:member) ->
    if String.lowercase_ascii m.name = String.lowercase_ascii name then (
      found := true;
      { m with status; last = (if last = "" then m.last else last) }
    ) else m
  ) in
  ( !found, { s with members } )

let upsert_member (m:member) (s:state) =
  let replaced = ref false in
  let members = s.members |> List.map (fun (x:member) ->
    if String.lowercase_ascii x.name = String.lowercase_ascii m.name then (replaced := true; m) else x
  ) in
  { s with members = if !replaced then members else members @ [m] }

let get_member name (s:state) =
  List.find_opt (fun (m:member) -> String.lowercase_ascii m.name = String.lowercase_ascii name) s.members

let add_post from text (s:state) =
  let p = { from; mentions = mentions_of_text text; text; ts = now_ms () } in
  (* wake mentioned waiting members *)
  let s = List.fold_left (fun st n ->
    match get_member n st with
    | Some m when m.status = "waiting" -> snd (set_member_status n "active" "mentioned on board" st)
    | _ -> st
  ) s p.mentions in
  let board = (s.board @ [p]) |> fun xs -> if List.length xs <= 12 then xs else List.filteri (fun i _ -> i >= List.length xs - 12) xs in
  { s with board }

let color code s = "\027[" ^ code ^ "m" ^ s ^ "\027[0m"
let dim s = color "2" s
let bold s = color "1" s

let status_color = function
  | "active" -> "1;32"
  | "waiting" -> "1;33"
  | "killed" -> "1;31"
  | _ -> "0"

let short s n = if String.length s <= n then s else String.sub s 0 (max 0 (n - 1)) ^ "…"

let render (s:state) =
  let header =
    match s.task with
    | None -> dim "swarm: idle (use /swarm <task>)"
    | Some task ->
        let members = s.members |> List.map (fun (m:member) ->
          color (status_color m.status) ("@" ^ m.name)
          ^ dim ("[" ^ String.sub m.status 0 1 ^ "]")
        ) |> String.concat " " in
        bold "swarm" ^ dim " | " ^ short task 48 ^ dim " | " ^ members
  in
  let board_lines =
    if (not s.show_board) || s.board = [] then []
    else
      let lines = s.board |> List.rev |> (fun xs -> if List.length xs <= 4 then xs else List.filteri (fun i _ -> i < 4) xs) |> List.rev in
      ("  " ^ dim "board:") ::
      (lines |> List.map (fun (p:post) ->
         "  " ^ dim ("@" ^ p.from ^ "> ") ^ short p.text 100))
  in
  String.concat "\n" (header :: board_lines)

let slot_texts_for (s:state) =
  [ ("prepend", "session.composer.top", render s) ]

let slot_texts_json (s:state) =
  Json.Array (List.map (fun (placement, path, text) ->
    Json.Object [
      ("placement", Json.String placement);
      ("path", Json.String path);
      ("text", Json.String text);
    ]) (slot_texts_for s))

let make_swarm task =
  let base = {
    task = Some task;
    show_board = true;
    members = [
      { name = "coordinator"; role = "coordinator"; status = "active"; last = "planning" };
      { name = "coder"; role = "worker"; status = "waiting"; last = "waiting for brief" };
      { name = "verifier"; role = "verifier"; status = "waiting"; last = "waiting for diff" };
      { name = "monitor"; role = "monitor"; status = "waiting"; last = "watching" };
    ];
    board = [];
  } in
  base
  |> add_post "coordinator" ("@coder brief: " ^ task ^ " (own the implementation; report diff summary)")
  |> add_post "coordinator" "@verifier review when @coder posts diff and run checks"
  |> add_post "coordinator" "@monitor sleep until progress stalls"

let cmd_status s =
  match s.task with
  | None -> [ "swarm: idle. Use /swarm <task>" ]
  | Some task ->
      let counts kind = s.members |> List.filter (fun m -> m.status = kind) |> List.length in
      [ Printf.sprintf "task: %s" task;
        Printf.sprintf "members: %d (active=%d waiting=%d killed=%d)" (List.length s.members) (counts "active") (counts "waiting") (counts "killed");
        "board: " ^ string_of_int (List.length s.board) ^ " posts (use /swarm board to toggle)" ]

let cmd_members s =
  if s.members = [] then ["swarm: no members"]
  else s.members |> List.map (fun m -> Printf.sprintf "@%s %-10s %-7s %s" m.name ("(" ^ m.role ^ ")") m.status m.last)

let normalize_name n =
  let n = trim n in
  let n = if starts_with ~prefix:"@" n then strip_prefix "@" n else n in
  String.lowercase_ascii n

let next_step s =
  match s.task with
  | None -> (s, ["swarm: idle. Use /swarm <task>"])
  | Some _ ->
      let has name = get_member name s <> None in
      let is status name = match get_member name s with Some m -> m.status = status | None -> false in
      if is "waiting" "coder" then
        let _, s = set_member_status "coder" "active" "implementing" s in
        let s = add_post "coder" "@coordinator started implementation (demo step)" s in
        (s, ["swarm: coder activated"])
      else if is "active" "coder" then
        let _, s = set_member_status "coder" "waiting" "posted diff summary" s in
        let _, s = set_member_status "verifier" "active" "reviewing diff" s in
        let s = add_post "coder" "@verifier diff ready (demo): updated files and added checks" s in
        (s, ["swarm: coder handed off to verifier"])
      else if is "active" "verifier" then
        let _, s = set_member_status "verifier" "waiting" "reported pass" s in
        let _, s = set_member_status "coordinator" "active" "summarizing" s in
        let s = add_post "verifier" "@coordinator checks passed (demo). no blocking issues" s in
        let s = add_post "coordinator" "@all swarm complete (demo). Use /swarm reset to clear." s in
        (s, ["swarm: verifier approved; swarm complete (demo)"])
      else if has "coordinator" then
        (s, ["swarm: no pending demo step (try /swarm say @coder ... or /swarm reset)"])
      else (s, ["swarm: no members"])

let help_lines = [
  "swarm commands:";
  "/swarm <task>            start a demo swarm";
  "/swarm status            show swarm status";
  "/swarm board             toggle board visibility";
  "/swarm members           list members";
  "/swarm say @name <msg>   post message (mentions wake waiting members)";
  "/swarm next              advance demo state one step";
  "/swarm kill @name        kill a member";
  "/swarm reset             clear swarm state";
]

let handle_command input (s:state) =
  let raw = trim (Option.value input ~default:"") in
  let raw = if starts_with ~prefix:"/swarm" raw then trim (strip_prefix "/swarm" raw) else raw in
  if raw = "" || raw = "help" then (s, help_lines)
  else if raw = "status" then (s, cmd_status s)
  else if raw = "members" then (s, cmd_members s)
  else if raw = "board" then
    let s = { s with show_board = not s.show_board } in
    save_state s;
    (s, [ if s.show_board then "swarm board: shown" else "swarm board: hidden" ])
  else if raw = "reset" then
    let s = empty_state in save_state s; (s, ["swarm: reset"])
  else if raw = "next" then
    let s, msgs = next_step s in save_state s; (s, msgs)
  else if starts_with ~prefix:"kill " raw then
    let name = normalize_name (strip_prefix "kill " raw) in
    let ok, s = set_member_status name "killed" "killed by coordinator" s in
    let s = if ok then add_post "coordinator" ("@" ^ name ^ " removed from swarm") s else s in
    save_state s;
    (s, [ if ok then "swarm: killed @" ^ name else "swarm: member not found: @" ^ name ])
  else if starts_with ~prefix:"say " raw then
    let rest = trim (strip_prefix "say " raw) in
    if rest = "" then (s, ["usage: /swarm say @name <message>"])
    else
      let s = add_post "you" rest s in
      save_state s;
      (s, ["swarm: posted to board"])
  else
    (* treat as new task *)
    let s = make_swarm raw in
    save_state s;
    (s, [ "swarm started (demo): " ^ short raw 60; "use /swarm next or /swarm status" ])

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
              ("title", Json.String "Swarm (demo)");
              ("description", Json.String "Local swarm board/state demo inspired by Antigravity swarm");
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

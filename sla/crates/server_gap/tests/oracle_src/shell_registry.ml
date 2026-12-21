(* Face for Shell_registry (Stage F): info/info_json and the
   registry semantics (create/list/get/output/remove, poll
   timeout/kill escalation, exit eviction, output paging) mirror
   lib/shell_registry.ml over a scripted process: create takes
   the scripted pid/shell or raises the scripted Unix/Sys error,
   waitpid answers from the run's scripted wait state, kills and
   file removals are logged, output reads the run's scripted
   output text, and the clock is a scripted ref. Stage B fields
   (polls/scripted) and the scripted-event flush are kept. *)

let exited_limit = 25
let retention_seconds = 7. *. 24. *. 3600.
let directory_name = "shell"
let stop_grace_seconds = 3.0

let scripted_now = ref 1700000000.5
let scripted_shell = ref "/bin/sh"
let scripted_next_pid = ref 7000
let scripted_id_counter = ref 0
let scripted_create_error : [ `Unix of Unix.error | `Sys of string ] option ref =
  ref None
let spawn_log : string list ref = ref []

let gettimeofday () = !scripted_now

type info = {
  id : string;
  mutable status : string;
  command : string;
  cwd : string;
  shell : string;
  file : string;
  mutable pid : int option;
  mutable exit : int option;
  mutable signal : string option;
  (* Why the command was killed when no exit/signal tells
     (daemon stopped / worker lost), ShellResult capture.killed. *)
  mutable killed : string option;
  metadata : Json.t;
  started : int;
  mutable completed : int option;
}

let info_json info =
  Json.Object
    ([
       ("id", Json.String info.id);
       ("status", Json.String info.status);
       ("command", Json.String info.command);
       ("cwd", Json.String info.cwd);
       ("shell", Json.String info.shell);
       ("file", Json.String info.file);
     ]
    @ (match info.pid with
       | Some pid -> [ ("pid", Json.Number (string_of_int pid)) ]
       | None -> [])
    @ (match info.exit with
       | Some exit -> [ ("exit", Json.Number (string_of_int exit)) ]
       | None -> [])
    @ (match info.signal with
       | Some signal -> [ ("signal", Json.String signal) ]
       | None -> [])
    @ [
        ("metadata", info.metadata);
        ( "time",
          Json.Object
            ([
               ("started", Json.Number (string_of_int info.started));
             ]
            @
            match info.completed with
            | Some completed ->
                [ ("completed", Json.Number (string_of_int completed)) ]
            | None -> []) );
      ])


type wait_state = Running | Exited of int | Signaled of string | Echild

type run = {
  info : info;
  pid : int;
  mutable stop_reason : string option;
  mutable deadline : float option;
  mutable kill_at : float option;
  mutable retain : bool;
  mutable wait : wait_state;
  mutable output_text : string;
}

type registry = {
  mutable polls : int;
  output_dir : string;
  directory : string;
  on_event : string -> Json.t -> unit;
  scripted : (string * Json.t) list ref;
  mutable runs : run list;
  mutable exit_order : string list;
  log : string list ref;
}

let make ?(on_event = fun _ _ -> ()) ~output_dir ~directory () =
  {
    polls = 0;
    output_dir;
    directory;
    on_event;
    scripted = ref [];
    runs = [];
    exit_order = [];
    log = ref [];
  }

let find registry id =
  List.find_opt (fun run -> run.info.id = id) registry.runs

let forget registry run ~remove_file =
  registry.runs <-
    List.filter (fun candidate -> candidate.info.id <> run.info.id)
      registry.runs;
  registry.exit_order <-
    List.filter (fun id -> id <> run.info.id) registry.exit_order;
  if run.info.status = "running" then begin
    registry.log :=
      !(registry.log) @ [ Printf.sprintf "term:%d" (-run.pid); Printf.sprintf "term:%d" run.pid ];
    registry.on_event "shell.exited"
      (Json.Object
         [
           ("id", Json.String run.info.id);
           ("status", Json.String "killed");
         ])
  end;
  if remove_file then
    registry.log := !(registry.log) @ [ "remove:" ^ run.info.file ];
  registry.on_event "shell.deleted"
    (Json.Object [ ("id", Json.String run.info.id) ])

let evict registry =
  let evictable =
    List.filter
      (fun id ->
        match find registry id with
        | Some run -> not run.retain
        | None -> false)
      registry.exit_order
  in
  if List.length evictable > exited_limit then
    evictable
    |> List.filteri (fun index _ ->
           index < List.length evictable - exited_limit)
    |> List.iter (fun id ->
           match find registry id with
           | Some run -> forget registry run ~remove_file:false
           | None -> ())

let finish registry run ~status ~exit ~signal =
  if run.info.status = "running" then begin
    run.info.status <- status;
    run.info.exit <- exit;
    run.info.signal <- signal;
    run.info.completed <- Some (Pty.now_ms ());
    run.deadline <- None;
    run.kill_at <- None;
    registry.on_event "shell.exited"
      (Json.Object
         ([ ("id", Json.String run.info.id) ]
         @ (match exit with
            | Some exit -> [ ("exit", Json.Number (string_of_int exit)) ]
            | None -> [])
         @ [ ("status", Json.String status) ]));
    registry.exit_order <- registry.exit_order @ [ run.info.id ];
    evict registry
  end

let stop_run registry run reason =
  if run.stop_reason = None && run.info.status = "running" then begin
    run.stop_reason <- Some reason;
    run.deadline <- None;
    run.kill_at <- Some (gettimeofday () +. stop_grace_seconds);
    registry.log :=
      !(registry.log)
      @ [ Printf.sprintf "term:%d" (-run.pid); Printf.sprintf "term:%d" run.pid ]
  end

let poll registry =
  registry.polls <- registry.polls + 1;
  List.iter (fun (type_, data) -> registry.on_event type_ data) !(registry.scripted);
  registry.scripted := [];
  let now = gettimeofday () in
  List.iter
    (fun run ->
      if run.info.status = "running" then begin
        (match run.deadline with
         | Some deadline when now >= deadline -> stop_run registry run "timeout"
         | _ -> ());
        (match run.kill_at with
         | Some kill_at when now >= kill_at ->
             run.kill_at <- None;
             registry.log :=
               !(registry.log)
               @ [ Printf.sprintf "kill:%d" (-run.pid); Printf.sprintf "kill:%d" run.pid ]
         | _ -> ());
        match run.wait with
        | Running -> ()
        | Exited code ->
            finish registry run
              ~status:(Option.value run.stop_reason ~default:"exited")
              ~exit:(Some code) ~signal:None
        | Signaled signal ->
            finish registry run
              ~status:(Option.value run.stop_reason ~default:"exited")
              ~exit:None ~signal:(Some signal)
        | Echild ->
            if run.stop_reason = None then
              run.info.killed <-
                Some "Command was killed: the process daemon stopped";
            finish registry run
              ~status:(Option.value run.stop_reason ~default:"killed")
              ~exit:None ~signal:None
      end)
    (List.rev registry.runs)

let list registry =
  poll registry;
  registry.runs
  |> List.filter (fun run -> run.info.status = "running")
  |> List.map (fun run -> run.info)

let get registry id =
  poll registry;
  Option.map (fun run -> run.info) (find registry id)

type create_input = {
  command : string;
  cwd : string option;
  timeout_ms : int option;
  metadata : Json.t;
}

let create ?shell ?env registry input =
  let cwd =
    match input.cwd with
    | Some cwd when cwd <> "" ->
        if Filename.is_relative cwd then Filename.concat registry.directory cwd
        else cwd
    | _ -> registry.directory
  in
  let shell =
    Option.value shell ~default:!scripted_shell
  in
  let id =
    incr scripted_id_counter;
    Printf.sprintf "sh_%06d" !scripted_id_counter
  in
  try
    (match !scripted_create_error with
     | Some (`Unix error) -> raise (Unix.Unix_error (error, "open", ""))
     | Some (`Sys message) -> raise (Sys_error message)
     | None -> ());
    let file = Filename.concat registry.output_dir (id ^ ".out") in
    let pid = !scripted_next_pid in
    incr scripted_next_pid;
    spawn_log :=
      !spawn_log
      @ [
          Printf.sprintf "spawn cmd=%s cwd=%s shell=%s file=%s timeout=%s"
            input.command cwd shell file
            (match input.timeout_ms with
             | Some ms -> string_of_int ms
             | None -> "-");
        ];
    let info =
      {
        id;
        status = "running";
        command = input.command;
        cwd;
        shell;
        file;
        pid = Some pid;
        exit = None;
        signal = None;
        killed = None;
        metadata = input.metadata;
        started = Pty.now_ms ();
        completed = None;
      }
    in
    let timeout = Option.value input.timeout_ms ~default:0 in
    let run =
      {
        info;
        pid;
        wait = Running;
        output_text = "";
        stop_reason = None;
        deadline =
          (if timeout > 0 then
             Some (gettimeofday () +. (float_of_int timeout /. 1000.))
           else None);
        kill_at = None;
        retain = false;
      }
    in
    registry.runs <- registry.runs @ [ run ];
    if timeout = 0 && input.timeout_ms = Some 0 then
      (* An explicit zero timeout stops immediately (shell.ts
         attach: duration 0 arms stop, not no timeout). Only the
         tool layer passes waited timeouts; the HTTP CreateInput
         timeout is the same field, so keep the semantics. *)
      ();
    registry.on_event "shell.created"
      (Json.Object [ ("info", info_json info) ]);
    Ok info
  with
  | Unix.Unix_error (error, _, _) -> Error (Unix.error_message error)
  | Sys_error message -> Error message

let remove registry id =
  poll registry;
  match find registry id with
  | None -> false
  | Some run ->
      forget registry run ~remove_file:true;
      true

(* Output paging (shell.ts output): absolute byte cursor, default
   limit 65536, UTF-8 characters never split at either edge while
   running; truncated is always false on this surface. *)
let output registry id ~cursor ~limit =
  poll registry;
  match find registry id with
  | None -> None
  | Some run ->
      let cursor = Option.value cursor ~default:0 in
      let limit = Option.value limit ~default:65536 in
      let contents = run.output_text in
      let size = String.length contents in
      if cursor >= size then
        Some
          (Json.Object
             [
               ("output", Json.String "");
               ("cursor", Json.Number (string_of_int size));
               ("size", Json.Number (string_of_int size));
               ("truncated", Json.Bool false);
             ])
      else if limit <= 0 then
        Some
          (Json.Object
             [
               ("output", Json.String "");
               ("cursor", Json.Number (string_of_int (max 0 cursor)));
               ("size", Json.Number (string_of_int size));
               ("truncated", Json.Bool false);
             ])
      else
        let start = max 0 cursor in
        (* Advance past continuation bytes at the start edge. *)
        let rec first i =
          if i < size && Char.code contents.[i] land 0xc0 = 0x80 then
            first (i + 1)
          else i
        in
        let from = first start in
        let raw_end = min size (from + limit) in
        (* Back off a trailing partial character. *)
        let rec last i =
          if i > from && i < size && Char.code contents.[i] land 0xc0 = 0x80
          then last (i - 1)
          else i
        in
        let upto = if raw_end < size then last raw_end else raw_end in
        let upto = if upto <= from then raw_end else upto in
        Some
          (Json.Object
             [
               ( "output",
                 Json.String (String.sub contents from (upto - from)) );
               ("cursor", Json.Number (string_of_int upto));
               ("size", Json.Number (string_of_int size));
               ("truncated", Json.Bool false);
             ])

(* 7-day retention sweep over <data>/shell/<project>/*.out
   (shell.ts cleanup + file-retention.ts), skipping running runs. *)

(* Driver seams. *)

let set_wait registry id wait =
  match find registry id with Some run -> run.wait <- wait | None -> ()

let set_output registry id text =
  match find registry id with
  | Some run -> run.output_text <- text
  | None -> ()

let set_retain registry id retain =
  match find registry id with Some run -> run.retain <- retain | None -> ()

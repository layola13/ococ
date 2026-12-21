(* Face for Pty (Stage F): info/info_json, Ticket, the ordinary
   registry and the Persistent local registry mirror lib/pty.ml
   semantics over a scripted proc (spawn/poll_proc/write/resize/
   kill are seams: spawn takes the scripted pid or raises the
   scripted Unix_error, output chunks and exits are queued by
   the driver and delivered by poll with the lib's buffer/cursor
   accounting, writes/resizes/kills are logged). Clocks and
   randomness are scripted refs (gettimeofday, Random.int for
   random_uuid, Message.Identifier.ascending as a counter,
   Tool_bash.select_shell as scripted_default_command, the base
   environment as scripted_env, Sys.getcwd/scripted_dirs for
   Persistent cwd checks, /proc foreground reads answer None).
   Stage B registry fields (polls/scripted/root/handoff) and the
   scripted-event flush in poll are kept. Persistent handoff is
   scripted (Ok value or Daemon_error raise). *)

let scripted_now = ref 1700000000.5
let scripted_rand_ints : int list ref = ref []
let scripted_default_command = ref "/bin/sh"
let scripted_spawn_error : Unix.error option ref = ref None
let scripted_next_pid = ref 5000
let scripted_id_counter = ref 0
let scripted_cwd = ref "/cwd"
let scripted_dirs : string list ref = ref [ "/"; "/cwd" ]
let scripted_env : (string * string) list ref = ref []
let spawn_log : string list ref = ref []

let gettimeofday () = !scripted_now
let exited_limit = 25
let replay_chunk = 64 * 1024
let now_ms () = int_of_float (gettimeofday () *. 1000.)

let random_int bound =
  match !scripted_rand_ints with
  | [] -> failwith "random_int: scripted stream exhausted"
  | value :: rest ->
      scripted_rand_ints := rest;
      if value < 0 || value >= bound then
        raise (Invalid_argument "index out of bounds")
      else value

let ascending () =
  incr scripted_id_counter;
  Printf.sprintf "%06d" !scripted_id_counter

let random_uuid () =
  let hex = "0123456789abcdef" in
  String.init 36 (fun i ->
      match i with
      | 8 | 13 | 18 | 23 -> '-'
      | 14 -> '4'
      | 19 -> hex.[8 + random_int 4]
      | _ -> hex.[random_int 16])

(* --- shell selection (shell/select.ts) --- *)

let shell_name file =
  Filename.basename file |> String.lowercase_ascii
  |> fun name ->
  if Filename.check_suffix name ".exe" then Filename.chop_suffix name ".exe"
  else name

let login_shell file =
  List.mem (shell_name file) [ "bash"; "dash"; "fish"; "ksh"; "sh"; "zsh" ]

let default_command () = !scripted_default_command

let environment_with overrides =
  let base = !scripted_env
  in
  let merged =
    List.fold_left
      (fun acc (key, value) ->
        (key, value) :: List.filter (fun (k, _) -> k <> key) acc)
      base overrides
  in
  let merged =
    List.fold_left
      (fun acc (key, value) ->
        (key, value) :: List.filter (fun (k, _) -> k <> key) acc)
      merged
      [ ("TERM", "xterm-256color"); ("OPENCODE_TERMINAL", "1") ]
  in
  List.map (fun (key, value) -> key ^ "=" ^ value) merged

(* --- process engine --- *)


type proc = {
  pid : int;
  mutable buffer : string;
  mutable cursor : int;
  mutable exit_code : int option;
  mutable closed : bool;
  mutable writes : string list;
  mutable resizes : (int * int) list;
  mutable kills : int list;
  mutable pending_chunks : string list;
  mutable pending_exit : int option;
}

let spawn ~command ~args ~cwd ~env ~cols ~rows =
  spawn_log :=
    !spawn_log
    @ [
        Printf.sprintf "spawn cmd=%s args=%s cwd=%s env=%s cols=%d rows=%d"
          command
          (String.concat "," args)
          cwd
          (String.concat "," (environment_with env))
          cols rows;
      ];
  (match !scripted_spawn_error with
   | Some error -> raise (Unix.Unix_error (error, "spawn", ""))
   | None -> ());
  let pid = !scripted_next_pid in
  incr scripted_next_pid;
  {
    pid;
    buffer = "";
    cursor = 0;
    exit_code = None;
    closed = false;
    writes = [];
    resizes = [];
    kills = [];
    pending_chunks = [];
    pending_exit = None;
  }

let kill_proc proc =
  if proc.exit_code = None then proc.kills <- proc.kills @ [ -proc.pid; proc.pid ]

let close_proc proc = proc.closed <- true

let write_proc proc data =
  if proc.exit_code = None && not proc.closed then
    proc.writes <- proc.writes @ [ data ]

let resize_proc proc ~cols ~rows =
  if not proc.closed then proc.resizes <- proc.resizes @ [ (cols, rows) ]

let poll_proc proc ~on_data ~on_exit =
  if not proc.closed then begin
    let chunks = proc.pending_chunks in
    proc.pending_chunks <- [];
    List.iter
      (fun data ->
        let start = proc.cursor in
        proc.cursor <- proc.cursor + String.length data;
        on_data ~start ~end_:proc.cursor data;
        proc.buffer <- proc.buffer ^ data;
        if String.length proc.buffer > 1024 * 1024 * 2 then
          proc.buffer <-
            String.sub proc.buffer
              (String.length proc.buffer - (1024 * 1024 * 2))
              (1024 * 1024 * 2))
      chunks;
    match proc.pending_exit with
    | Some code when proc.exit_code = None ->
        proc.pending_exit <- None;
        proc.exit_code <- Some code;
        on_exit code
    | _ -> ()
  end

let replay_from proc cursor =
  let end_ = proc.cursor in
  let from =
    match cursor with
    | Some (-1) -> end_
    | Some value when value >= 0 -> value
    | Some _ -> 0
    | None -> 0
  in
  let buffer_start = end_ - String.length proc.buffer in
  let offset = max 0 (from - buffer_start) in
  ( String.sub proc.buffer offset (String.length proc.buffer - offset),
    end_,
    max from buffer_start )

(* --- wire protocol (pty/protocol.ts) --- *)

let meta_frame cursor =
  "\x00" ^ Json.to_string (Json.Object [ ("cursor", Json.Number (string_of_int cursor)) ])

let chunks data =
  let rec go offset acc =
    if offset >= String.length data then List.rev acc
    else
      let take = min replay_chunk (String.length data - offset) in
      go (offset + take) (String.sub data offset take :: acc)
  in
  go 0 []

let valid_utf8 s =
  let len = String.length s in
  let rec go i =
    if i >= len then true
    else
      let c = Char.code s.[i] in
      if c < 0x80 then go (i + 1)
      else
        let width, min_value =
          if c >= 0xc2 && c <= 0xdf then (2, 0x80)
          else if c >= 0xe0 && c <= 0xef then (3, 0x800)
          else if c >= 0xf0 && c <= 0xf4 then (4, 0x10000)
          else (0, 0)
        in
        if width = 0 || i + width > len then false
        else
          let value = ref (c land (0x7f lsr width)) in
          let ok = ref true in
          for j = 1 to width - 1 do
            let cc = Char.code s.[i + j] in
            if cc land 0xc0 <> 0x80 then ok := false;
            value := (!value lsl 6) lor (cc land 0x3f)
          done;
          !ok && !value >= min_value && !value <= 0x10ffff
          && not (!value >= 0xd800 && !value <= 0xdfff)
          && go (i + width)
  in
  go 0

(* Inbound client frames are UTF-8 text or binary; invalid UTF-8
   input is dropped. *)
let decode_input data = if valid_utf8 data then Some data else None

(* --- connect tickets (pty/ticket.ts) --- *)

module Ticket = struct
  type scope = {
    pty_id : string option;
    mcp_client : string option;
    directory : string option;
    workspace_id : string option;
  }

  let scope ?directory ?workspace_id pty_id =
    { pty_id = Some pty_id; mcp_client = None; directory; workspace_id }

  type stored = { scope : scope; expires : float }

  type t = {
    tickets : (string, stored) Hashtbl.t;
    ttl_seconds : float;
    capacity : int;
  }

  let make ?(ttl_seconds = 60.) () =
    { tickets = Hashtbl.create 64; ttl_seconds; capacity = 10_000 }

  let issue t scope =
    if Hashtbl.length t.tickets >= t.capacity then begin
      let now = gettimeofday () in
      Hashtbl.filter_map_inplace
        (fun _ stored -> if stored.expires > now then Some stored else None)
        t.tickets
    end;
    let ticket = random_uuid () in
    Hashtbl.replace t.tickets ticket
      { scope; expires = gettimeofday () +. t.ttl_seconds };
    (ticket, max 1 (int_of_float (Float.round t.ttl_seconds)))

  let consume t scope ticket =
    match Hashtbl.find_opt t.tickets ticket with
    | Some stored
      when stored.scope = scope && stored.expires > gettimeofday () ->
        Hashtbl.remove t.tickets ticket;
        true
    | _ -> false

  let json (ticket, expires_in) =
    Json.Object
      [
        ("ticket", Json.String ticket);
        ("expires_in", Json.Number (string_of_int expires_in));
      ]
end

(* --- ordinary PTY registry (core/src/pty.ts) --- *)

type info = {
  id : string;
  mutable title : string;
  command : string;
  args : string list;
  cwd : string;
  mutable status : string;
  pid : int;
  mutable exit_code : int option;
}

let info_json info =
  Json.Object
    ([
       ("id", Json.String info.id);
       ("title", Json.String info.title);
       ("command", Json.String info.command);
       ("args", Json.Array (List.map (fun arg -> Json.String arg) info.args));
       ("cwd", Json.String info.cwd);
       ("status", Json.String info.status);
       ("pid", Json.Number (string_of_int info.pid));
     ]
    @
    match info.exit_code with
    | Some code -> [ ("exitCode", Json.Number (string_of_int code)) ]
    | None -> [])

type subscriber = {
  on_data : string -> unit;
  on_end : int option -> unit;
  mutable active : bool;
  mutable detached : bool;
  mutable pending : string list;
  mutable ended : int option option;
}

type session = {
  info : info;
  proc : proc;
  subscribers : (int, subscriber) Hashtbl.t;
  mutable next_token : int;
}

type attachment = {
  replay : string;
  cursor : int;
  write : string -> unit;
  activate : unit -> unit;
  detach : unit -> unit;
}

type registry = {
  mutable sessions : session list;
  mutable exit_order : string list;
  on_event : string -> Json.t -> unit;
  directory : string;
  mutable polls : int;
  scripted : (string * Json.t) list ref;
}

let make_registry ?(on_event = fun _ _ -> ()) ~directory () =
  { sessions = []; exit_order = []; on_event; directory; polls = 0; scripted = ref [] }

let find_session registry id =
  List.find_opt (fun session -> session.info.id = id) registry.sessions

let notify_end session event =
  Hashtbl.iter
    (fun _ subscriber ->
      if not subscriber.active then subscriber.ended <- Some event
      else try subscriber.on_end event with _ -> ())
    session.subscribers;
  Hashtbl.clear session.subscribers

let teardown session =
  if session.info.status = "running" then kill_proc session.proc;
  notify_end session None

let remove_session registry id =
  match find_session registry id with
  | None -> ()
  | Some session ->
      registry.sessions <-
        List.filter (fun candidate -> candidate.info.id <> id) registry.sessions;
      registry.exit_order <-
        List.filter (fun candidate -> candidate <> id) registry.exit_order;
      teardown session;
      close_proc session.proc;
      registry.on_event "pty.deleted"
        (Json.Object [ ("id", Json.String id) ])

let poll_session registry session =
  poll_proc session.proc
    ~on_data:(fun ~start:_ ~end_:_ chunk ->
      let dead = ref [] in
      Hashtbl.iter
        (fun token subscriber ->
          if not subscriber.active then
            subscriber.pending <- subscriber.pending @ [ chunk ]
          else
            try subscriber.on_data chunk
            with _ -> dead := token :: !dead)
        session.subscribers;
      List.iter (Hashtbl.remove session.subscribers) !dead)
    ~on_exit:(fun code ->
      if session.info.status <> "exited" then begin
        session.info.status <- "exited";
        session.info.exit_code <- Some code;
        notify_end session (Some code);
        registry.exit_order <- registry.exit_order @ [ session.info.id ];
        registry.on_event "pty.exited"
          (Json.Object
             [
               ("id", Json.String session.info.id);
               ("exitCode", Json.Number (string_of_int code));
             ]);
        while List.length registry.exit_order > exited_limit do
          match registry.exit_order with
          | oldest :: _ -> remove_session registry oldest
          | [] -> ()
        done
      end)


let poll registry =
  registry.polls <- registry.polls + 1;
  List.iter (fun (type_, data) -> registry.on_event type_ data) !(registry.scripted);
  registry.scripted := [];
  List.iter (poll_session registry) registry.sessions

let list registry =
  poll registry;
  List.map (fun session -> session.info) registry.sessions

let get registry id =
  poll registry;
  Option.map (fun session -> session.info) (find_session registry id)

type create_input = {
  command : string option;
  args : string list;
  cwd : string option;
  title : string option;
  env : (string * string) list;
}

let create registry input =
  let id = "pty_" ^ ascending () in
  let command =
    match input.command with
    | Some command when command <> "" -> command
    | _ -> default_command ()
  in
  let args =
    if login_shell command then input.args @ [ "-l" ] else input.args
  in
  let cwd =
    match input.cwd with
    | Some cwd when cwd <> "" -> cwd
    | _ -> registry.directory
  in
  try
    let proc = spawn ~command ~args ~cwd ~env:input.env ~cols:80 ~rows:24 in
    let title =
      match input.title with
      | Some title when title <> "" -> title
      | _ ->
          "Terminal "
          ^ String.sub id (String.length id - 4) 4
    in
    let info =
      {
        id;
        title;
        command;
        args;
        cwd;
        status = "running";
        pid = proc.pid;
        exit_code = None;
      }
    in
    let session =
      { info; proc; subscribers = Hashtbl.create 4; next_token = 0 }
    in
    registry.sessions <- registry.sessions @ [ session ];
    registry.on_event "pty.created"
      (Json.Object [ ("info", info_json info) ]);
    Ok info
  with Unix.Unix_error (error, _, _) ->
    Error (Unix.error_message error)

let update registry id ~title ~size =
  poll registry;
  match find_session registry id with
  | None -> None
  | Some session ->
      (match title with
       | Some title when title <> "" -> session.info.title <- title
       | _ -> ());
      (match size with
       | Some (cols, rows) when session.info.status = "running" ->
           resize_proc session.proc ~cols ~rows
       | _ -> ());
      registry.on_event "pty.updated"
        (Json.Object [ ("info", info_json session.info) ]);
      Some session.info

let remove registry id =
  poll registry;
  if find_session registry id = None then false
  else begin
    remove_session registry id;
    true
  end

let write registry id data =
  poll registry;
  match find_session registry id with
  | None -> false
  | Some session ->
      if session.info.status = "running" then write_proc session.proc data;
      true

let attach registry id ~cursor ~on_data ~on_end =
  poll registry;
  match find_session registry id with
  | None -> Error `Not_found
  | Some session ->
      if session.info.status <> "running" then Error `Exited
      else begin
        let token = session.next_token in
        session.next_token <- token + 1;
        let subscriber =
          {
            on_data;
            on_end;
            active = false;
            detached = false;
            pending = [];
            ended = None;
          }
        in
        Hashtbl.replace session.subscribers token subscriber;
        let replay, end_cursor, _available = replay_from session.proc cursor in
        Ok
          {
            replay;
            cursor = end_cursor;
            write =
              (fun data ->
                if session.info.status = "running" then
                  write_proc session.proc data);
            activate =
              (fun () ->
                if not subscriber.active && not subscriber.detached then begin
                  subscriber.active <- true;
                  try
                    List.iter subscriber.on_data subscriber.pending;
                    subscriber.pending <- [];
                    match subscriber.ended with
                    | Some event -> subscriber.on_end event
                    | None -> ()
                  with _ -> Hashtbl.remove session.subscribers token
                end);
            detach =
              (fun () ->
                subscriber.detached <- true;
                subscriber.pending <- [];
                subscriber.ended <- None;
                Hashtbl.remove session.subscribers token);
          }
      end

let shutdown registry =
  List.iter teardown registry.sessions;
  List.iter (fun session -> close_proc session.proc) registry.sessions;
  registry.sessions <- [];
  registry.exit_order <- []

(* --- persistent PTY registry (core/src/persistent-pty/index.ts) --- *)

(* Driver seams: queue proc output/exit for the next poll. *)

let queue_output registry id chunk =
  match find_session registry id with
  | Some session -> session.proc.pending_chunks <- session.proc.pending_chunks @ [ chunk ]
  | None -> ()

let queue_exit registry id code =
  match find_session registry id with
  | Some session -> session.proc.pending_exit <- Some code
  | None -> ()


module Persistent = struct
  type role = Controller | Observer

  let role_string = function Controller -> "controller" | Observer -> "observer"

  type event =
    | Output of { start : int; end_ : int; data : string }
    | Resized of { cols : int; rows : int; generation : int; checkpoint : string }
    | Exited of { exit_code : int option; final_offset : int }
    | Controller_changed of { attachment_id : string option; generation : int }
    | Title_changed of string
    | Foreground_changed of string option

  type attachment = {
    info : Json.t;
    role : role;
    generation : int;
    replay_requested : int;
    replay_available : int;
    replay_end : int;
    replay_truncated : bool;
    replay_data : string;
    activate : unit -> unit;
    detach : unit -> unit;
  }

  type subscriber = {
    attachment_id : string;
    mutable role : role;
    on_event : event -> unit;
    on_end : unit -> unit;
    mutable active : bool;
    mutable detached : bool;
    mutable pending : event list;
    mutable ended : bool;
  }

  type terminal = {
    numeric_id : int;
    id : string;
    session_id : string;
    mutable shell_title : string;
    mutable user_title : string option;
    command : string;
    args : string list;
    cwd : string;
    proc : proc;
    mutable cols : int;
    mutable rows : int;
    mutable generation : int;
    mutable controller : string option;
    mutable subscribers : subscriber list;
    (* Physical lines for snapshot/read: completed lines plus the
       live partial line. *)
    mutable lines : string list;
    mutable current_line : string;
    mutable column : int;
    mutable foreground : string option;
    started_at : int;
    mutable exited_at : int option;
  }

  (* --- daemon transport (persistent-pty/daemon.ts) --- *)

  type daemon_error = {
    kind : string;
    message : string;
    pid : int option;
  }

  exception Daemon_error of daemon_error

  let daemon_error kind message = Daemon_error { kind; message; pid = None }

  type registry = {
    mutable polls : int;
    root : string;
    handoff : Json.t option;
    on_event : string -> Json.t -> unit;
    scripted : (string * Json.t) list ref;
    mutable terminals : terminal list;
    mutable next_id : int;
    current : (string, string) Hashtbl.t;
    mutable handoff_expires_at : int;
  }

  let scripted_handoff : (Json.t option, daemon_error) result ref = ref (Ok None)

  let make ?(on_event = fun _ _ -> ()) ?root ?handoff () =
    {
      polls = 0;
      root = (match root with Some root -> root | None -> "");
      handoff;
      on_event;
      scripted = ref [];
      terminals = [];
      next_id = 1;
      current = Hashtbl.create 16;
      handoff_expires_at = 0;
    }

  let find registry id =
    List.find_opt (fun terminal -> terminal.id = id) registry.terminals

  let title_of (terminal : terminal) =
    Option.value terminal.user_title ~default:terminal.shell_title


  let foreground_process (terminal : terminal) =
    if terminal.proc.exit_code <> None then None else terminal.foreground

  let info_json (terminal : terminal) =
    let status =
      if terminal.proc.exit_code = None then "running" else "exited"
    in
    Json.Object
      ([
         ("id", Json.String terminal.id);
         ("title", Json.String (title_of terminal));
         ("command", Json.String terminal.command);
         ( "args",
           Json.Array (List.map (fun arg -> Json.String arg) terminal.args) );
         ("cwd", Json.String terminal.cwd);
         ("status", Json.String status);
         ("pid", Json.Number (string_of_int terminal.proc.pid));
       ]
      @ (match terminal.proc.exit_code with
         | Some code -> [ ("exitCode", Json.Number (string_of_int code)) ]
         | None -> [])
      @ [
          ("sessionID", Json.String terminal.session_id);
          ( "userTitle",
            match terminal.user_title with
            | Some title -> Json.String title
            | None -> Json.Null );
          ( "foregroundProcess",
            match foreground_process terminal with
            | Some name -> Json.String name
            | None -> Json.Null );
          ( "size",
            Json.Object
              [
                ("cols", Json.Number (string_of_int terminal.cols));
                ("rows", Json.Number (string_of_int terminal.rows));
              ] );
          ( "output",
            Json.Object
              [
                ( "head",
                  Json.Number
                    (string_of_int
                       (terminal.proc.cursor
                       - String.length terminal.proc.buffer)) );
                ("tail", Json.Number (string_of_int terminal.proc.cursor));
              ] );
        ])

  let emit (terminal : terminal) event =
    terminal.subscribers <-
      List.filter
        (fun subscriber ->
          if subscriber.detached then false
          else if not subscriber.active then begin
            subscriber.pending <- subscriber.pending @ [ event ];
            true
          end
          else
            try
              subscriber.on_event event;
              true
            with _ -> false)
        terminal.subscribers

  (* Feed raw output into the physical-line model, capturing OSC
     0/2 titles. Escape sequences are consumed, not rendered. *)
  let feed (terminal : terminal) data =
    let len = String.length data in
    let rec go i =
      if i < len then
        match data.[i] with
        | '\x1b' when i + 1 < len && data.[i + 1] = '[' ->
            let rec skip j =
              if j < len && not (data.[j] >= '@' && data.[j] <= '~') then
                skip (j + 1)
              else j + 1
            in
            go (skip (i + 2))
        | '\x1b' when i + 1 < len && data.[i + 1] = ']' ->
            let rec find_end j =
              if j >= len then len
              else if data.[j] = '\x07' then j
              else if data.[j] = '\x1b' && j + 1 < len && data.[j + 1] = '\\'
              then j
              else find_end (j + 1)
            in
            let stop = find_end (i + 2) in
            let body = String.sub data (i + 2) (stop - i - 2) in
            (match String.index_opt body ';' with
             | Some semi ->
                 let code = String.sub body 0 semi in
                 if code = "0" || code = "2" then begin
                   let title =
                     String.sub body (semi + 1)
                       (String.length body - semi - 1)
                   in
                   if title <> terminal.shell_title then begin
                     terminal.shell_title <- title;
                     if terminal.user_title = None then
                       emit terminal (Title_changed title)
                   end
                 end
             | None -> ());
            go (if stop < len && data.[stop] = '\x07' then stop + 1 else stop + 2)
        | '\x1b' -> go (i + 2)
        | '\n' ->
            terminal.lines <- terminal.lines @ [ terminal.current_line ];
            if List.length terminal.lines > 10000 then
              terminal.lines <-
                List.filteri (fun index _ -> index >= 1000) terminal.lines;
            terminal.current_line <- "";
            terminal.column <- 0;
            go (i + 1)
        | '\r' ->
            terminal.column <- 0;
            go (i + 1)
        | '\x08' ->
            if terminal.column > 0 then
              terminal.column <- terminal.column - 1;
            go (i + 1)
        | '\t' ->
            let spaces = 8 - (terminal.column mod 8) in
            terminal.current_line <-
              terminal.current_line ^ String.make spaces ' ';
            terminal.column <- terminal.column + spaces;
            go (i + 1)
        | c when c >= ' ' ->
            (* Copy a whole UTF-8 sequence as-is. *)
            let width =
              let code = Char.code c in
              if code < 0x80 then 1
              else if code >= 0xf0 then 4
              else if code >= 0xe0 then 3
              else 2
            in
            let take = min width (len - i) in
            let glyph = String.sub data i take in
            let line = terminal.current_line in
            terminal.current_line <-
              (if terminal.column >= String.length line then
                 line
                 ^ String.make (terminal.column - String.length line) ' '
                 ^ glyph
               else
                 String.sub line 0 terminal.column ^ glyph
                 ^ String.sub line
                     (min (String.length line) (terminal.column + take))
                     (max 0
                        (String.length line - terminal.column - take)));
            terminal.column <- terminal.column + 1;
            go (i + take)
        | _ -> go (i + 1)
    in
    go 0

  let screen_lines (terminal : terminal) count =
    let all = terminal.lines @ [ terminal.current_line ] in
    let total = List.length all in
    let kept =
      if total <= count then all
      else List.filteri (fun index _ -> index >= total - count) all
    in
    kept @ List.init (max 0 (count - List.length kept)) (fun _ -> "")

  let remove_terminal registry (terminal : terminal) ~publish =
    registry.terminals <-
      List.filter (fun candidate -> candidate.id <> terminal.id)
        registry.terminals;
    if Hashtbl.find_opt registry.current terminal.session_id = Some terminal.id
    then Hashtbl.remove registry.current terminal.session_id;
    List.iter
      (fun subscriber ->
        if subscriber.active then
          try subscriber.on_end () with _ -> ()
        else subscriber.ended <- true)
      terminal.subscribers;
    terminal.subscribers <- [];
    if terminal.proc.exit_code = None then kill_proc terminal.proc;
    close_proc terminal.proc;
    if publish then
      registry.on_event "persistent-pty.removed"
        (Json.Object
           [
             ("sessionID", Json.String terminal.session_id);
             ("ptyID", Json.String terminal.id);
           ])

  let poll_terminal registry (terminal : terminal) =
    let had_subscribers = terminal.subscribers <> [] in
    poll_proc terminal.proc
      ~on_data:(fun ~start ~end_ chunk ->
        feed terminal chunk;
        emit terminal (Output { start; end_; data = chunk }))
      ~on_exit:(fun code ->
        terminal.exited_at <- Some (now_ms ());
        emit terminal
          (Exited
             { exit_code = Some code; final_offset = terminal.proc.cursor });
        (* A visible exit removes the terminal (index.ts
           removeVisibleExit); an unwatched exit stays listed. *)
        if had_subscribers then remove_terminal registry terminal ~publish:true);
    let foreground = foreground_process terminal in
    if foreground <> terminal.foreground then begin
      terminal.foreground <- foreground;
      emit terminal (Foreground_changed foreground)
    end


  let poll_local registry =
    List.iter (poll_terminal registry) (List.rev registry.terminals)

  let poll registry =
    registry.polls <- registry.polls + 1;
    List.iter (fun (type_, data) -> registry.on_event type_ data) !(registry.scripted);
    registry.scripted := [];
    poll_local registry

  let list_local registry session_id =
    poll_local registry;
    registry.terminals
    |> List.filter (fun terminal ->
           match session_id with
           | None -> true
           | Some session_id -> terminal.session_id = session_id)
    |> List.map info_json

  let get_local registry id =
    poll_local registry;
    Option.map info_json (find registry id)

  type create_input = {
    command : string option;
    args : string list;
    cwd : string option;
    title : string;
    env : (string * string) list;
    cols : int option;
    rows : int option;
  }

  let create_local ?numeric_id registry ~session_id input =
    let cwd =
      match input.cwd with
      | Some cwd when cwd <> "" ->
          if Filename.is_relative cwd then
            Filename.concat !scripted_cwd cwd
          else cwd
      | _ -> "/"
    in
    let is_directory =
      List.mem cwd !scripted_dirs
    in
    if not is_directory then
      Error (`Invalid_cwd (cwd, "cwd is not a directory: " ^ cwd))
    else
      let command =
        match input.command with
        | Some command when command <> "" -> command
        | _ -> default_command ()
      in
      let cols = Option.value input.cols ~default:80 in
      let rows = Option.value input.rows ~default:24 in
      try
        let proc =
          spawn ~command ~args:input.args ~cwd ~env:input.env ~cols ~rows
        in
        let numeric_id =
          match numeric_id with
          | Some id ->
              registry.next_id <- max registry.next_id (id + 1);
              id
          | None ->
              let id = registry.next_id in
              registry.next_id <- id + 1;
              id
        in
        let terminal =
          {
            numeric_id;
            id = Printf.sprintf "pty_persistent_%d" numeric_id;
            session_id;
            shell_title = input.title;
            user_title = None;
            command;
            args = input.args;
            cwd;
            proc;
            cols;
            rows;
            generation = 0;
            controller = None;
            subscribers = [];
            lines = [];
            current_line = "";
            column = 0;
            foreground = None;
            started_at = now_ms ();
            exited_at = None;
          }
        in
        registry.terminals <- registry.terminals @ [ terminal ];
        let info = info_json terminal in
        registry.on_event "persistent-pty.added"
          (Json.Object
             [
               ("sessionID", Json.String session_id);
               ("terminal", info);
             ]);
        Ok info
      with Unix.Unix_error (error, _, _) ->
        Error (`Unavailable (Unix.error_message error))

  let mark_current registry (terminal : terminal) =
    Hashtbl.replace registry.current terminal.session_id terminal.id

  let do_resize registry (terminal : terminal) ~cols ~rows =
    if cols <> terminal.cols || rows <> terminal.rows then begin
      terminal.cols <- cols;
      terminal.rows <- rows;
      terminal.generation <- terminal.generation + 1;
      resize_proc terminal.proc ~cols ~rows;
      emit terminal
        (Resized
           {
             cols;
             rows;
             generation = terminal.generation;
             checkpoint = terminal.proc.buffer;
           })
    end;
    mark_current registry terminal

  let resize_local registry id ~cols ~rows ~attachment_id:_ =
    poll_local registry;
    match find registry id with
    | None -> false
    | Some terminal ->
        do_resize registry terminal ~cols ~rows;
        true

  let control_local registry id ~attachment_id ~cols ~rows =
    poll_local registry;
    match find registry id with
    | None -> false
    | Some terminal ->
        if terminal.controller = Some attachment_id then
          do_resize registry terminal ~cols ~rows;
        true

  let input_local registry id ~attachment_id ~cols ~rows data =
    poll_local registry;
    match find registry id with
    | None -> false
    | Some terminal ->
        if terminal.controller = Some attachment_id then begin
          do_resize registry terminal ~cols ~rows;
          if terminal.proc.exit_code = None then
            write_proc terminal.proc data
        end;
        true

  let rename_local registry id title =
    poll_local registry;
    match find registry id with
    | None -> None
    | Some terminal ->
        terminal.user_title <- title;
        let info = info_json terminal in
        registry.on_event "persistent-pty.updated"
          (Json.Object
             [
               ("sessionID", Json.String terminal.session_id);
               ("terminal", info);
             ]);
        Some info

  let snapshot_local registry id =
    poll_local registry;
    match find registry id with
    | None -> None
    | Some terminal ->
        let lines = screen_lines terminal terminal.rows in
        Some
          (Json.Object
             [
               ("info", info_json terminal);
               ("text", Json.String (String.concat "\n" lines));
               ( "checkpoint",
                 Json.String (Websocket.base64_encode terminal.proc.buffer) );
               ( "cursor",
                 Json.Object
                   [
                     ( "x",
                       Json.Number
                         (string_of_int
                            (String.length terminal.current_line)) );
                     ( "y",
                       Json.Number
                         (string_of_int
                            (min (terminal.rows - 1)
                               (List.length terminal.lines))) );
                   ] );
             ])

  let read_local registry ~session_id ~lines =
    poll_local registry;
    match Hashtbl.find_opt registry.current session_id with
    | None -> None
    | Some id -> (
        match find registry id with
        | Some terminal when terminal.session_id = session_id ->
            let count = Option.value lines ~default:terminal.rows in
            let rows = screen_lines terminal count in
            Some
              (Json.Object
                 [
                   ("ptyID", Json.String terminal.id);
                   ("title", Json.String (title_of terminal));
                   ("cwd", Json.String terminal.cwd);
                   ( "foregroundProcess",
                     match foreground_process terminal with
                     | Some name -> Json.String name
                     | None -> Json.Null );
                   ( "screen",
                     Json.Object
                       [
                         ("text", Json.String (String.concat "\n" rows));
                         ("cols", Json.Number (string_of_int terminal.cols));
                         ("rows", Json.Number (string_of_int terminal.rows));
                         ( "cursor",
                           Json.Object
                             [
                               ( "x",
                                 Json.Number
                                   (string_of_int
                                      (String.length
                                         terminal.current_line)) );
                               ( "y",
                                 Json.Number
                                   (string_of_int
                                      (min (terminal.rows - 1)
                                         (List.length terminal.lines))) );
                             ] );
                       ] );
                 ])
        | _ ->
            Hashtbl.remove registry.current session_id;
            None)

  let remove_local registry id =
    poll_local registry;
    match find registry id with
    | None -> false
    | Some terminal ->
        remove_terminal registry terminal ~publish:true;
        true

  let shutdown_local registry =
    List.iter
      (fun terminal -> remove_terminal registry terminal ~publish:false)
      (List.rev registry.terminals);
    Hashtbl.clear registry.current

  let remove_session_local registry session_id =
    poll_local registry;
    registry.terminals
    |> List.filter (fun terminal -> terminal.session_id = session_id)
    |> List.iter (fun terminal ->
           remove_terminal registry terminal ~publish:true);
    Hashtbl.remove registry.current session_id

  let attach_local registry id ~cursor ~attachment_id ~role ~takeover ~on_event
      ~on_end =
    poll_local registry;
    match find registry id with
    | None -> Error `Not_found
    | Some terminal ->
        let granted =
          match role with
          | Observer -> Observer
          | Controller -> (
              match terminal.controller with
              | None -> Controller
              | Some current when current = attachment_id || takeover ->
                  Controller
              | Some _ -> Observer)
        in
        let subscriber =
          {
            attachment_id;
            role = granted;
            on_event;
            on_end;
            active = false;
            detached = false;
            pending = [];
            ended = false;
          }
        in
        terminal.subscribers <- terminal.subscribers @ [ subscriber ];
        if granted = Controller then begin
          let changed = terminal.controller <> Some attachment_id in
          terminal.controller <- Some attachment_id;
          if changed then begin
            terminal.generation <- terminal.generation + 1;
            emit terminal
              (Controller_changed
                 {
                   attachment_id = Some attachment_id;
                   generation = terminal.generation;
                 })
          end;
          mark_current registry terminal
        end;
        let replay, end_offset, available =
          replay_from terminal.proc (Some cursor)
        in
        Ok
          {
            info = info_json terminal;
            role = granted;
            generation = terminal.generation;
            replay_requested = cursor;
            replay_available = available;
            replay_end = end_offset;
            replay_truncated = available > cursor;
            replay_data = replay;
            activate =
              (fun () ->
                if not subscriber.active && not subscriber.detached then begin
                  subscriber.active <- true;
                  try
                    List.iter subscriber.on_event subscriber.pending;
                    subscriber.pending <- [];
                    if subscriber.ended then subscriber.on_end ()
                  with _ -> subscriber.detached <- true
                end);
            detach =
              (fun () ->
                subscriber.detached <- true;
                subscriber.pending <- [];
                terminal.subscribers <-
                  List.filter
                    (fun candidate -> candidate != subscriber)
                    terminal.subscribers;
                if terminal.controller = Some attachment_id then begin
                  terminal.controller <- None;
                  terminal.generation <- terminal.generation + 1;
                  emit terminal
                    (Controller_changed
                       {
                         attachment_id = None;
                         generation = terminal.generation;
                       })
                end);
          }

  (* --- daemon wire + client transport (daemon.ts) --- *)


  let list registry session_id = list_local registry session_id
  let get registry id = get_local registry id
  let create registry ~session_id input = create_local registry ~session_id input
  let resize registry id ~cols ~rows ~attachment_id =
    resize_local registry id ~cols ~rows ~attachment_id
  let control registry id ~attachment_id ~cols ~rows =
    control_local registry id ~attachment_id ~cols ~rows
  let input registry id ~attachment_id ~cols ~rows data =
    input_local registry id ~attachment_id ~cols ~rows data
  let rename registry id title = rename_local registry id title
  let snapshot registry id = snapshot_local registry id
  let read registry ~session_id ~lines = read_local registry ~session_id ~lines
  let remove registry id = remove_local registry id

  let shutdown registry =
    registry.handoff_expires_at <- 0;
    shutdown_local registry

  let handoff registry =
    match !scripted_handoff with
    | Error error -> raise (Daemon_error error)
    | Ok prepared ->
        (match prepared with
         | Some handoff ->
             registry.handoff_expires_at <-
               Option.value
                 (match Json.find "expiresAt" handoff with
                  | Some value -> Json.as_int value
                  | None -> None)
                 ~default:0
         | None -> ());
        prepared

  let attach registry id ~cursor ~attachment_id ~role ~takeover ~on_event
      ~on_end =
    attach_local registry id ~cursor ~attachment_id ~role ~takeover ~on_event
      ~on_end

  (* Driver seams. *)

  let queue_output registry id chunk =
    match find registry id with
    | Some terminal ->
        terminal.proc.pending_chunks <- terminal.proc.pending_chunks @ [ chunk ]
    | None -> ()

  let queue_exit registry id code =
    match find registry id with
    | Some terminal -> terminal.proc.pending_exit <- Some code
    | None -> ()

  let set_foreground registry id foreground =
    match find registry id with
    | Some terminal -> terminal.foreground <- foreground
    | None -> ()
end

(* Http_engine stub face for the mcp_remote differential
   oracle: the request/spawn surface lib/mcp_remote.ml touches,
   driven by script queues the oracle fills scenario by
   scenario. No real network or curl process runs.

   - request pops one scripted collected outcome (or an Error)
     and logs method/url/headers/body/curl argv.
   - spawn pops one scripted byte stream: the bytes are put in
     a pipe the caller reads as the engine's stdout; a forked
     sleeper child owns the pid (kill/waitpid in kill_stream
     behave) and, in hold mode, keeps the write end open so
     the reader blocks until killed (EOF then follows the
     kill, like a real engine child). In eof mode the child
     closes the write end at once, so the reader sees the
     bytes then EOF. err_fd is a fresh pipe read end.
   The SLA harness mirrors the same scripts into MrHost; the
   log lines are byte-identical on both sides. *)

type spawned = { pid : int; out : Unix.file_descr; err_fd : Unix.file_descr }

type collected = {
  raw : string;
  stderr : string;
  status : Unix.process_status;
  timed_out : bool;
}

type request_step =
  | Req_error of string
  | Req_collected of collected

type spawn_step =
  | Spawn_error of string
  | Spawn_stream of { data : string; hold : bool }

let request_steps : request_step Queue.t = Queue.create ()
let spawn_steps : spawn_step Queue.t = Queue.create ()
let log_lines : string list ref = ref []
let children : int list ref = ref []

let reset () =
  Queue.clear request_steps;
  Queue.clear spawn_steps;
  log_lines := []

let push_request step = Queue.add step request_steps
let push_spawn step = Queue.add step spawn_steps
let drain_log () =
  let lines = List.rev !log_lines in
  log_lines := [];
  lines

let esc text =
  let buf = Buffer.create (String.length text + 8) in
  String.iter
    (fun c ->
      match c with
      | '"' -> Buffer.add_string buf "\\\""
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | c when Char.code c >= 32 && Char.code c <= 126 ->
          Buffer.add_char buf c
      | c -> Buffer.add_string buf (Printf.sprintf "\\x%02x" (Char.code c)))
    text;
  Buffer.contents buf

let log_call kind ~method_ ~url ~headers ~body ~curl_argv =
  let header_text =
    headers
    |> List.map (fun (name, value) -> name ^ ": " ^ value)
    |> String.concat ";"
  in
  let argv_text = String.concat " " (curl_argv "CONFIG") in
  log_lines :=
    Printf.sprintf "%s %s [%s] headers=[%s] body=[%s] argv=[%s]" kind method_
      (esc url) (esc header_text) (esc body) (esc argv_text)
    :: !log_lines

let request ?curl_path:_ ?stdin_text:_ ?deadline:_ ?cap:_ ~method_ ~url
    ~headers ~body ~redirects:_ ~curl_argv () =
  log_call "http_request" ~method_ ~url ~headers
    ~body:(Option.value ~default:"<none>" body)
    ~curl_argv;
  match Queue.take_opt request_steps with
  | Some (Req_error message) -> Error message
  | Some (Req_collected collected) -> Ok collected
  | None -> Error "http_engine stub: no scripted request step"

let write_all fd text =
  let bytes = Bytes.of_string text in
  let rec loop offset =
    if offset < Bytes.length bytes then
      let written = Unix.write fd bytes offset (Bytes.length bytes - offset) in
      loop (offset + written)
  in
  loop 0

let spawn ?curl_path:_ ?stdin_text:_ ~method_ ~url ~headers ~body
    ~redirects:_ ~curl_argv () =
  log_call "http_spawn" ~method_ ~url ~headers
    ~body:(Option.value ~default:"<none>" body)
    ~curl_argv;
  match Queue.take_opt spawn_steps with
  | Some (Spawn_error message) -> Error message
  | Some (Spawn_stream { data; hold }) ->
      let out_read, out_write = Unix.pipe ~cloexec:true () in
      write_all out_write data;
      let err_read, err_write = Unix.pipe ~cloexec:true () in
      Unix.close err_write;
      (match Unix.fork () with
       | 0 ->
           (* Sleeper child: owns the pid; holds the write end
              open in hold mode so EOF follows the kill. *)
           (try Unix.close out_read with _ -> ());
           (try Unix.close err_read with _ -> ());
           if not hold then (try Unix.close out_write with _ -> ());
           (try
              while true do
                Unix.sleepf 60.0
              done
            with _ -> ());
           exit 0
       | pid ->
           children := pid :: !children;
           Unix.close out_write;
           Ok { pid; out = out_read; err_fd = err_read })
  | None -> Error "http_engine stub: no scripted spawn step"

(* Kill any sleeper children a scenario left behind (held
   streams whose reader thread is gone). *)
let reap_children () =
  List.iter
    (fun pid ->
      (try Unix.kill pid Sys.sigkill with _ -> ());
      (try ignore (Unix.waitpid [] pid) with _ -> ()))
    !children;
  children := []

(* AK2 cli differential script tables (oracle side).

   The oracle driver resets these tables per case and fills them
   from the case script; oracle stubs consult them for every
   host effect (clock, ids, env, fs roots, http, subprocess,
   terminal). The SLA harness mirrors the same tables in
   CliState and the same case scripts, so both sides observe
   identical host behavior. Observable host events append
   canonical lines to [log]; drivers drain it after each case. *)

let clock = ref 1700000000000L
let rand_counter = ref 0
let id_counter = ref 0

let tick () =
  let v = !clock in
  clock := Int64.add v 1000L;
  v

let now_ms () = tick ()

let rand_int bound =
  let v = !rand_counter in
  incr rand_counter;
  (v * 37 + 11) mod bound

let next_id prefix =
  incr id_counter;
  Printf.sprintf "%s%06d" prefix !id_counter

(* canonical observable-event log *)
let log_lines : string list ref = ref []

let log line = log_lines := !log_lines @ [ line ]

let drain_log () =
  let out = !log_lines in
  log_lines := [];
  out

(* env script: driver putenv's these; absent keys are putenv "" *)
let env_table : (string * string) list ref = ref []

let set_env pairs =
  env_table := pairs;
  List.iter (fun (k, v) -> Unix.putenv k v) pairs

let clear_env_keys keys = List.iter (fun k -> Unix.putenv k "") keys

(* fs root for the case (temp FIX dir); paths under it are
   normalized to $FIX in canonical output *)
let fix_root = ref ""

(* http script: (method, url) -> (status, headers, body) queue *)
type http_response = { status : int; headers : (string * string) list; body : string }

let http_queue : ((string * string) * http_response) list ref = ref []
let http_calls : (string * string * string) list ref = ref []

let http_respond ~method_ ~url ~body =
  http_calls := !http_calls @ [ (method_, url, body) ];
  let rec take acc = function
    | [] -> None
    | ((m, u), r) :: rest ->
        if m = method_ && u = url then begin
          http_queue := List.rev acc @ rest;
          Some r
        end
        else take (((m, u), r) :: acc) rest
  in
  take [] !http_queue

(* subprocess script: argv0 -> (exit code, stdout, stderr) *)
let proc_queue : (string * (int * string * string)) list ref = ref []
let proc_calls : string list ref = ref []

let proc_respond argv =
  let key = String.concat " " argv in
  proc_calls := !proc_calls @ [ key ];
  let rec take acc = function
    | [] -> None
    | (k, r) :: rest ->
        if k = key then begin
          proc_queue := List.rev acc @ rest;
          Some r
        end
        else take ((k, r) :: acc) rest
  in
  take [] !proc_queue

(* terminal script *)
let stdin_bytes = ref ""
let stdin_pos = ref 0
let winsize = ref (80, 24)
let is_tty = ref false
let isatty _fd = !is_tty

let read_stdin_byte () =
  if !stdin_pos >= String.length !stdin_bytes then None
  else begin
    let c = !stdin_bytes.[!stdin_pos] in
    incr stdin_pos;
    Some c
  end

(* AE12-S2b: last prompt message id captured from a scripted
   POST .../prompt body, for %MSGID% template substitution in
   poll script bodies (the poll after-filter keys on it). *)
let last_msg_id = ref ""

(* pty script: output bytes a spawned pty child emits *)
let pty_output = ref ""
let pty_pid_counter = ref 10000
let pty_inputs : string list ref = ref []

let reset () =
  clock := 1700000000000L;
  rand_counter := 0;
  id_counter := 0;
  log_lines := [];
  http_queue := [];
  http_calls := [];
  proc_queue := [];
  proc_calls := [];
  stdin_bytes := "";
  stdin_pos := 0;
  winsize := (80, 24);
  is_tty := false;
  pty_output := "";
  pty_pid_counter := 10000;
  pty_inputs := [];
  last_msg_id := ""

(* S2: http raw/exit scripting + simulated provider script *)

type http_script = {
  raw : string option;
  status : int;
  headers : (string * string) list;
  body : string;
  exit_code : int;
  stderr : string;
  spawn_error : string option;
}

let http_scripts : ((string * string) * http_script) list ref = ref []

(* AE12-S2b: script keys match URLs with generated ses_/msg_
   ids (26 base62 chars) normalized to ses_ID/msg_ID, so a
   script can name /api/session/ses_ID/... before the id is
   generated. Script bodies may carry %MSGID%, replaced by
   the message id captured from the prompt POST body. *)
let normalize_id_url url =
  let n = String.length url in
  let buf = Buffer.create n in
  let is_id_char c =
    (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z')
    || (c >= 'a' && c <= 'z')
  in
  let rec go i =
    if i >= n then ()
    else if
      i + 30 <= n
      && (String.sub url i 4 = "ses_" || String.sub url i 4 = "msg_")
      && (let rec all j = j >= i + 30 || (is_id_char url.[j] && all (j + 1)) in
          all (i + 4))
    then begin
      Buffer.add_string buf (String.sub url i 4 ^ "ID");
      go (i + 30)
    end
    else begin
      Buffer.add_char buf url.[i];
      go (i + 1)
    end
  in
  go 0;
  Buffer.contents buf

let subst_msgid text =
  let needle = "%MSGID%" in
  let nl = String.length needle in
  let buf = Buffer.create (String.length text) in
  let rec go i =
    if i >= String.length text then ()
    else if i + nl <= String.length text && String.sub text i nl = needle
    then begin
      Buffer.add_string buf !last_msg_id;
      go (i + nl)
    end
    else begin
      Buffer.add_char buf text.[i];
      go (i + 1)
    end
  in
  go 0;
  Buffer.contents buf

let http_script_of ~method_ ~url =
  let url = normalize_id_url url in
  let rec go acc = function
    | [] -> None
    | ((m, u), script) :: rest ->
        if m = method_ && u = url then begin
          http_scripts := List.rev acc @ rest;
          Some
            { script with
              raw = Option.map subst_msgid script.raw;
              body = subst_msgid script.body }
        end
        else go (((m, u), script) :: acc) rest
  in
  go [] !http_scripts

let quote s = Printf.sprintf "%S" s

let http_log_call ~method_ ~url ~body =
  (match body with
   | Some text ->
       let needle = "\"id\":\"msg_" in
       let nl = String.length needle in
       let rec find i =
         if i + nl > String.length text then None
         else if String.sub text i nl = needle then Some (i + nl - 4)
         else find (i + 1)
       in
       (match find 0 with
        | Some start when start + 30 <= String.length text ->
            last_msg_id := String.sub text start 30
        | _ -> ())
   | None -> ());
  log
    (Printf.sprintf "http %s %s %s" method_ url
       (quote (Option.value body ~default:"")))

(* simulated provider script *)
let sim_started = ref false
let sim_generation = ref 0
let sim_registrations : Json.t list ref = ref []
let sim_ensure_error : string option ref = ref None
let sim_url = ref "ws://127.0.0.1:4096"

type sim_invoke = {
  updates : Json.t list;
  completion : Json.t;
}

let sim_invokes : sim_invoke list ref = ref []
let sim_stream_chunks : string list ref = ref []
let sim_stream_error : string option ref = ref None

let sim_pop_invoke () =
  match !sim_invokes with
  | [] -> None
  | head :: rest ->
      sim_invokes := rest;
      Some head

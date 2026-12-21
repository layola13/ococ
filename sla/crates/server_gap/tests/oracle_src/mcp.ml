(* Face for Mcp (Stage F): tool/content/call_result/socket_attach
   types verbatim from lib/mcp.ml; attach_socket and tools_call
   are scripted. attach_socket records the call, fires
   on_transport (deliver/ended) before the handshake as the lib
   does, waits for the scripted gate (the thread-scheduling seam:
   the driver opens the gate after exercising pre-settle
   buffering/detach, then polls for settle), and returns the
   scripted outcome; an Error outcome calls ended first, as the
   lib does. ended is idempotent. tools_call records the call
   and returns the scripted outcome. *)

type tool = {
  server : string;
  name : string;
  title : string option;
  description : string option;
  input_schema : Json.t;
  output_schema : Json.t option;
  annotations : Json.t option;
  meta : Json.t option;
  codemode : bool;
}

type content =
  | Text of string
  | Media of { data : string; mime_type : string; uri : string option }

type call_result = {
  is_error : bool;
  content : content list;
  blocks : Json.t list;
  structured : Json.t option;
  meta : Json.t option;
}

type client = {
  id : int;
  mutable listed_tools : tool list;
  mutable closed : bool;
}

type socket_attach = {
  client : client;
  deliver : string -> unit;
  ended : unit -> unit;
}

let log : string list ref = ref []
let next_id = ref 0
let gate_open = ref true
let settled = ref true
let scripted_tools : tool list ref = ref []
let scripted_send_lines : string list ref = ref []
let scripted_attach_error : string option ref = ref None
let scripted_call : (call_result, string) result ref =
  ref
    (Ok
       {
         is_error = false;
         content = [];
         blocks = [];
         structured = None;
         meta = None;
       })

let attach_socket ?(version = "2.5.1") ?elicitation ?on_tools_changed
    ?on_close ?on_transport ~directory ~name ~timeout_ms ~send () =
  ignore version;
  ignore elicitation;
  ignore on_tools_changed;
  ignore on_close;
  incr next_id;
  let id = !next_id in
  log :=
    !log
    @ [
        Printf.sprintf "attach id=%d dir=%s name=%s timeout=%d" id directory
          name timeout_ms;
      ];
  let client = { id; listed_tools = []; closed = false } in
  let deliver text =
    if not client.closed then log := !log @ [ "deliver:" ^ text ]
  in
  let ended () =
    if not client.closed then begin
      client.closed <- true;
      log := !log @ [ Printf.sprintf "ended:%d" id ]
    end
  in
  (match on_transport with Some f -> f deliver ended | None -> ());
  settled := false;
  while not !gate_open do
    Thread.delay 0.001
  done;
  let result =
    match !scripted_attach_error with
    | Some message ->
        ended ();
        Error message
    | None ->
        client.listed_tools <- !scripted_tools;
        (* The lib's outbound thread forwards client lines to
           send; the face emits the scripted lines so send is
           observable. *)
        List.iter send !scripted_send_lines;
        Ok { client; deliver; ended }
  in
  settled := true;
  result

let tools_call ?elicitation ?session_id ~timeout_ms client ~name ~arguments =
  ignore elicitation;
  ignore session_id;
  log :=
    !log
    @ [
        Printf.sprintf "call id=%d timeout=%d tool=%s args=%s" client.id
          timeout_ms name
          (match arguments with
           | Some value -> Json.to_string value
           | None -> "-");
      ];
  if client.closed then Error "Connection closed" else !scripted_call

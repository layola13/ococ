(* ococ real-module subset: lib/message.ml (574 lines, last
   touched fe8d69d) embedded verbatim as module Message below,
   plus a driver exercising model-ref parse/format + rejection,
   error classification/normalization, user/assistant/shell/
   location constructors with fixed id/time, fail_unsettled_tools,
   llm_user_text, truncate_title (ASCII + astral UTF-8), and id
   shape (prefix/length only: ids carry time+random). The module
   body is unmodified. *)

module Message = struct
(* Session message model aligned with opencode packages/schema:
   session-message.ts (Session.Message.Info), session-id.ts,
   identifier.ts, model.ts (Model.Ref), tool.ts (Tool.Content),
   token-usage.ts, session-error.ts.

   Current opencode has no separate "part" records in the current
   contract: an assistant message carries [content], an array of
   AssistantContent tagged [text] / [reasoning] / [tool]. The old
   message.part.* surface is V1-only. Field names below follow the
   original JSON naming (providerID, credentialID, rawFinish, ...).
   Times are DateTimeUtcFromMillis: milliseconds since epoch. *)

module Identifier = struct
  (* identifier.ts: 26 chars, 12 hex chars of time/counter then
     14 base62 random chars. ascending for msg_, descending for ses_. *)
  let chars =
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"

  let last_timestamp = ref 0L
  let counter = ref 0

  let create ~descending =
    let timestamp =
      Int64.of_float (Unix.gettimeofday () *. 1000.)
    in
    if timestamp <> !last_timestamp then begin
      last_timestamp := timestamp;
      counter := 0
    end;
    incr counter;
    let current =
      Int64.add (Int64.shift_left timestamp 12) (Int64.of_int !counter)
    in
    let value = if descending then Int64.lognot current else current in
    let time =
      String.init 12 (fun i ->
          let byte_index = i / 2 in
          let byte =
            Int64.to_int
              (Int64.logand
                 (Int64.shift_right_logical value (40 - (8 * byte_index)))
                 0xffL)
          in
          let nibble = if i mod 2 = 0 then byte lsr 4 else byte land 0xf in
          "0123456789abcdef".[nibble])
    in
    let random =
      String.init 14 (fun _ -> chars.[Random.int 62])
    in
    time ^ random

  let ascending () = create ~descending:false
  let descending () = create ~descending:true
end

let () = Random.self_init ()

(* Session.Message.ID: "msg_" ^ ascending() *)
let create_id () = "msg_" ^ Identifier.ascending ()

(* Session.ID: "ses_" ^ descending() *)
let create_session_id () = "ses_" ^ Identifier.descending ()

type json =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | Array of json list
  | Object of (string * json) list

(* Model.Ref *)
type model_ref = { id : string; providerID : string; variant : string option }

let parse_model_ref input =
  match String.index_opt input '/' with
  | None | Some 0 -> invalid_arg ("Invalid model reference: " ^ input)
  | Some provider_end ->
      let providerID = String.sub input 0 provider_end in
      let rest =
        String.sub input (provider_end + 1)
          (String.length input - provider_end - 1)
      in
      let id, variant =
        match String.index_opt rest '#' with
        | None -> (rest, None)
        | Some i ->
            ( String.sub rest 0 i,
              Some (String.sub rest (i + 1) (String.length rest - i - 1)) )
      in
      if
        id = "" || String.contains providerID '#'
        || (match variant with
            | Some v -> v = "" || String.contains v '#'
            | None -> false)
      then invalid_arg ("Invalid model reference: " ^ input);
      { id; providerID; variant }

let model_ref_to_string ref =
  ref.providerID ^ "/" ^ ref.id
  ^ (match ref.variant with None -> "" | Some v -> "#" ^ v)

(* SessionError.Error *)
type error = {
  type_ : string;
  message : string;
  status : int option;
  retryAfterMs : int option;
}

(* to-session-error.ts classification for errors that reach a
   surface as a bare message string: the free-usage refusal
   (429 FreeUsageLimitError, wording from runner_provider) is
   provider.free-limit, which drives the FreeLimitNotice and
   the Go upsell; everything else stays unknown. *)
let error_of_message message =
  let contains needle =
    let n = String.length message and m = String.length needle in
    let rec go i =
      i + m <= n && (String.sub message i m = needle || go (i + 1))
    in
    go 0
  in
  let type_ =
    if
      contains "FreeUsageLimitError"
      || contains "Free usage limit reached"
    then "provider.free-limit"
    else "unknown"
  in
  { type_; message; status = None; retryAfterMs = None }

(* to-session-error.ts legacyNames: a provider failure kind
   (rate-limit, quota, auth, ...) becomes its session error type
   (provider.rate-limit, ...) at every surface that records or
   reports it; already-normalized types pass through. *)
let normalize_error (error : error) : error =
  let starts prefix =
    String.length error.type_ >= String.length prefix
    && String.sub error.type_ 0 (String.length prefix) = prefix
  in
  if
    starts "provider." || starts "compaction." || starts "tool."
    || List.mem error.type_ [ "unknown"; "aborted"; "output-limit" ]
  then error
  else
    let type_ =
      match error.type_ with
      | "rate-limit" -> "provider.rate-limit"
      | "quota" -> "provider.quota"
      | "context-overflow" | "payload-too-large" | "media-limit"
      | "invalid-reasoning" | "invalid-request" ->
          "provider.invalid-request"
      | "auth" -> "provider.auth"
      | "content-policy" | "content-filter" -> "provider.content-filter"
      | "internal" -> "provider.internal"
      | "unknown-provider" -> "provider.unknown"
      | "invalid-output" | "incomplete-stream" ->
          "provider.invalid-output"
      | "timeout" | "network" -> "provider.transport"
      | "unsupported" -> "provider.unsupported-operation"
      | "provider-configuration" -> "unknown"
      | other -> "provider." ^ other
    in
    { error with type_ }

(* TokenUsage.Info *)
type tokens = {
  input : float;
  output : float;
  reasoning : float;
  cache_read : float;
  cache_write : float;
}

(* Tool.Content *)
type tool_content =
  | ToolText of { text : string }
  | ToolFile of { uri : string; mime : string; name : string option }

(* Session.Message.ToolState, tagged by status *)
type tool_state =
  | Streaming of { input : string }
  | Running of {
      input : (string * json) list;
      metadata : (string * json) list;
      data : json option;
    }
  | Completed of {
      input : (string * json) list;
      content : tool_content list;
      metadata : (string * json) list option;
    }
  | Error of {
      input : (string * json) list;
      error : error;
      content : tool_content list option;
      metadata : (string * json) list option;
    }

let tool_state_status = function
  | Streaming _ -> "streaming"
  | Running _ -> "running"
  | Completed _ -> "completed"
  | Error _ -> "error"

(* Session.Message.AssistantContent, tagged by type.
   This is the current-contract equivalent of message parts. *)
type assistant_content =
  | Text of { text : string; native : (string * json) list option }
  | Reasoning of {
      text : string;
      native : (string * json) list option;
      time_created : int64 option;
      time_completed : int64 option;
    }
  (* Canonical compaction part (ai schema/messages.ts): an
     encrypted checkpoint (Responses) or a summary text
     (Anthropic), replayed only to its originating provider/API.
     It appears in native compaction windows, not in ordinary
     session replies. *)
  | Compaction_part of {
      provider : string;
      id : string option;
      encrypted : string option;
      text : string option;
    }
  | Tool of {
      id : string;
      name : string;
      executed : bool option;
      native : (string * json) list option;
      state : tool_state;
      time_created : int64;
      time_ran : int64 option;
      time_completed : int64 option;
    }

let assistant_content_type = function
  | Text _ -> "text"
  | Reasoning _ -> "reasoning"
  | Compaction_part _ -> "compaction"
  | Tool _ -> "tool"

type base = {
  id : string;
  metadata : (string * json) list option;
  time_created : int64;
}

let now_ms () = Int64.of_float (Unix.gettimeofday () *. 1000.)

let base ?id ?metadata ?time_created () =
  {
    id = Option.value id ~default:(create_id ());
    metadata;
    time_created = Option.value time_created ~default:(now_ms ());
  }

(* publish-stream-event.ts failUnsettledTools: a tool call left
   streaming/running when the step settles (interrupt, provider
   failure) fails with the aborted error, so history always
   carries a tool output for every call -- otherwise the next
   request is rejected ("No tool output found for function
   call ..."). *)
let tools_interrupted_error : error =
  {
    type_ = "aborted";
    message = "Tool execution interrupted";
    status = None;
    retryAfterMs = None;
  }

let fail_unsettled_tools content =
  List.map
    (function
      | Tool ({ state = Streaming _; _ } as tool) ->
          Tool
            {
              tool with
              state =
                Error
                  {
                    input = [];
                    error = tools_interrupted_error;
                    content = None;
                    metadata = None;
                  };
              time_completed = Some (now_ms ());
            }
      | Tool ({ state = Running { input; metadata; _ }; _ } as tool) ->
          Tool
            {
              tool with
              state =
                Error
                  {
                    input;
                    error = tools_interrupted_error;
                    content = None;
                    metadata =
                      (if metadata = [] then None else Some metadata);
                  };
              time_completed = Some (now_ms ());
            }
      | other -> other)
    content

(* Location.Ref (schema/src/location.ts) *)
type location_ref = { directory : string; workspaceID : string option }

(* Shell.Output (schema/src/shell.ts) *)
type shell_output = {
  output : string;
  cursor : int;
  size : int;
  truncated : bool;
}

(* Session.Message.Info variants (session-message.ts). *)
type compaction_status =
  | Compaction_running of { summary : string }
  | Compaction_completed of {
      model : model_ref option;
      credentialID : string option;
      native_messages : json list option;
      (* Native record keys other than [messages], preserved so an
         export/import round trip keeps the whole native record. *)
      native_extra : (string * json) list;
      summary : string;
      cost : float option;
      tokens : tokens option;
    }
  | Compaction_failed of {
      error : error;
      cost : float option;
      tokens : tokens option;
    }
(* Session.Message.Assistant snapshot / retry (session-message.ts) *)
type assistant_snapshot = {
  start : string option;
  end_ : string option;
  files : string list option;
}

type assistant_retry = { attempt : int; at : int64; error : error }

type t =
  | User of {
      base : base;
      text : string;
      files : json list option;
      agents : json list option;
      skills : json list option;
    }
  | Assistant of {
      base : base;
      agent : string;
      model : model_ref;
      credentialID : string option;
      content : assistant_content list;
      snapshot : assistant_snapshot option;
      finish : string option;
      rawFinish : string option;
      native : (string * json) list option;
      cost : float option;
      tokens : tokens option;
      error : error option;
      retry : assistant_retry option;
      time_first_token : int64 option;
      time_streamed : int64 option;
      time_completed : int64 option;
    }
  | System of { base : base; text : string; description : string option }
  | Synthetic of { base : base; text : string; description : string option }
  | AgentSelected of {
      base : base;
      agent : string;
      previous : string option;
    }
  | ModelSelected of {
      base : base;
      model : model_ref;
      previous : model_ref option;
    }
  | Idle of { base : base; outcome : string; error : error option }
  | Compaction of {
      base : base;
      reason : string; (* auto | manual *)
      status : compaction_status;
    }
  | LocationSwitched of {
      base : base;
      location : location_ref;
      projectID : string option;
      subpath : string option;
      previous :
        (location_ref * string option * string option) option;
        (* previous location, projectID, subpath *)
    }
  | Skill of { base : base; skill : string; name : string; text : string }
  | Shell of {
      base : base;
      shellID : string;
      command : string;
      status : string; (* running | exited | timeout | killed *)
      exit : float option;
      output : shell_output option;
      time_completed : int64 option;
    }

let type_name = function
  | User _ -> "user"
  | Assistant _ -> "assistant"
  | System _ -> "system"
  | Synthetic _ -> "synthetic"
  | AgentSelected _ -> "agent-switched"
  | ModelSelected _ -> "model-switched"
  | Idle _ -> "idle"
  | Compaction _ -> "compaction"
  | LocationSwitched _ -> "location-switched"
  | Skill _ -> "skill"
  | Shell _ -> "shell"

let base_of = function
  | User m -> m.base
  | Assistant m -> m.base
  | System m -> m.base
  | Synthetic m -> m.base
  | AgentSelected m -> m.base
  | ModelSelected m -> m.base
  | Idle m -> m.base
  | Compaction m -> m.base
  | LocationSwitched m -> m.base
  | Skill m -> m.base
  | Shell m -> m.base

let id message = (base_of message).id

let time_created message = (base_of message).time_created

let user ?id ?metadata ?files ?agents ?skills ?time_created text =
  User { base = base ?id ?metadata ?time_created (); text; files; agents; skills }

let model_selected ?previous model =
  ModelSelected { base = base (); model; previous }

let system ?metadata ?description text =
  System { base = base ?metadata (); text; description }

let synthetic ?metadata ?description text =
  Synthetic { base = base ?metadata (); text; description }

let assistant ?id ?metadata ?credentialID ?snapshot ?finish ?rawFinish
    ?native ?cost ?tokens ?error ?retry ?time_created ?time_first_token
    ?time_streamed ?time_completed ~agent ~model content =
  Assistant
    {
      base = base ?id ?metadata ?time_created ();
      agent;
      model;
      credentialID;
      content;
      snapshot;
      finish;
      rawFinish;
      native;
      cost;
      tokens;
      error;
      retry;
      time_first_token;
      time_streamed;
      time_completed;
    }

let assistant_text ?metadata ?credentialID ?finish ?cost ?tokens
    ?time_completed ~agent ~model text =
  assistant ?metadata ?credentialID ?finish ?cost ?tokens ?time_completed
    ~agent ~model [ Text { text; native = None } ]

let idle ?metadata ?error outcome =
  Idle { base = base ?metadata (); outcome; error }

let location_switched ?metadata ?projectID ?subpath ?previous location =
  LocationSwitched
    { base = base ?metadata (); location; projectID; subpath; previous }

let skill ?metadata ~skill ~name text =
  Skill { base = base ?metadata (); skill; name; text }

let shell ?id ?metadata ?exit ?output ?time_completed ?time_created ~shellID
    ~command ~status () =
  Shell
    {
      base = base ?id ?metadata ?time_created ();
      shellID;
      command;
      status;
      exit;
      output;
      time_completed;
    }

(* Display/search text: user/system/synthetic text, or the assistant
   text content joined in order. Reasoning and tool content excluded,
   matching the original search index reading assistant text. *)
let text_of = function
  | User m -> m.text
  | System m -> m.text
  | Synthetic m -> m.text
  | Assistant m ->
      m.content
      |> List.filter_map (function
           | Text t -> Some t.text
           | Reasoning _ | Compaction_part _ | Tool _ -> None)
      |> String.concat ""
  | Skill m -> m.text
  | AgentSelected _ | ModelSelected _ | Idle _ | Compaction _
  | LocationSwitched _ | Shell _ ->
      ""

(* to-llm-message.ts user-role text for the notice variants:
   location-switched, skill, and shell (background shell results
   enter context through their completion inbox item instead). *)
let llm_user_text = function
  | LocationSwitched { location; _ } ->
      Some
        ("The working directory has been changed to " ^ location.directory
       ^ ".")
  | Skill { text; _ } -> Some text
  | Shell { base; command; output; _ } ->
      let background =
        match base.metadata with
        | Some fields ->
            List.assoc_opt "background" fields = Some (Bool true)
        | None -> false
      in
      if background then None
      else
        Some
          ("The following shell command was executed by the user:\n\n\
            Command:\n" ^ command ^ "\n\nOutput:\n"
          ^ (match output with Some o -> o.output | None -> ""))
  | User _ | Assistant _ | System _ | Synthetic _ | AgentSelected _
  | ModelSelected _ | Idle _ | Compaction _ ->
      None

(* session/title.ts truncate: at most 100 UTF-16 code units, else
   head(value, 97) ^ "..." where head counts UTF-16 units and never
   splits a code point (util/text-boundary.ts). *)
let truncate_title value =
  let units = ref 0 in
  let cut = ref None in
  let i = ref 0 in
  let n = String.length value in
  while !i < n do
    let byte = Char.code value.[!i] in
    let len, width =
      if byte < 0x80 then (1, 1)
      else if byte < 0xe0 then (2, 1)
      else if byte < 0xf0 then (3, 1)
      else (4, 2)
    in
    if !units + width > 97 && !cut = None then cut := Some !i;
    units := !units + width;
    i := !i + min len (n - !i)
  done;
  if !units <= 100 then value
  else
    match !cut with
    | Some index -> String.sub value 0 index ^ "..."
    | None -> value ^ "..."
end

(* ---- driver ---- *)
open Message

let () =
  let ref1 = parse_model_ref "anthropic/claude-sonnet#high" in
  Printf.printf "model=%s provider=%s variant=%s roundtrip=%s\n" ref1.id
    ref1.providerID
    (Option.value ref1.variant ~default:"-")
    (model_ref_to_string ref1);
  let ref2 = parse_model_ref "openai/gpt-5" in
  Printf.printf "model2=%s variant=%s\n" (model_ref_to_string ref2)
    (Option.value ref2.variant ~default:"-");
  List.iter
    (fun bad ->
      match parse_model_ref bad with
      | _ -> Printf.printf "bad %S accepted\n" bad
      | exception Invalid_argument msg ->
          Printf.printf "bad %S rejected: %s\n" bad msg)
    [ "noslash"; "/leading"; "prov/"; "prov/id#"; "prov#x/id" ];
  let e1 = error_of_message "FreeUsageLimitError: slow down" in
  let e2 = error_of_message "connection reset" in
  Printf.printf "err1=%s err2=%s\n" e1.type_ e2.type_;
  List.iter
    (fun t ->
      let n =
        normalize_error
          { type_ = t; message = "m"; status = None; retryAfterMs = None }
      in
      Printf.printf "normalize %s -> %s\n" t n.type_)
    [
      "rate-limit";
      "quota";
      "context-overflow";
      "auth";
      "content-filter";
      "internal";
      "unknown-provider";
      "invalid-output";
      "timeout";
      "provider-configuration";
      "weird-kind";
      "provider.auth";
      "aborted";
    ];
  let u = user ~id:"msg_1" ~time_created:1000L "hello pipeline" in
  Printf.printf "user type=%s id=%s at=%Ld text=%s\n" (type_name u) (id u)
    (time_created u) (text_of u);
  let a =
    assistant ~id:"msg_2" ~time_created:2000L ~agent:"build"
      ~model:ref1
        [
          Reasoning
            {
              text = "thinking";
              native = None;
              time_created = Some 1500L;
              time_completed = Some 1600L;
            };
          Text { text = "answer "; native = None };
          Tool
            {
              id = "call_1";
              name = "read";
              executed = Some true;
              native = None;
              state =
                Completed
                  {
                    input = [ ("path", String "/tmp/x") ];
                    content = [ ToolText { text = "file body" } ];
                    metadata = None;
                  };
              time_created = 1700L;
              time_ran = Some 1750L;
              time_completed = Some 1800L;
            };
          Text { text = "done"; native = None };
        ]
  in
  Printf.printf "assistant type=%s text=%s\n" (type_name a) (text_of a);
  (match a with
   | Assistant m ->
       List.iter
         (fun c ->
           Printf.printf "content %s\n" (assistant_content_type c))
         m.content
   | _ -> print_endline "not assistant");
  let unsettled =
    fail_unsettled_tools
      [
        Tool
          {
            id = "call_2";
            name = "bash";
            executed = None;
            native = None;
            state = Streaming { input = "{\"cmd\":" };
            time_created = 1900L;
            time_ran = None;
            time_completed = None;
          };
        Tool
          {
            id = "call_3";
            name = "edit";
            executed = None;
            native = None;
            state =
              Running
                {
                  input = [ ("path", String "/tmp/y") ];
                  metadata = [ ("k", Int 3) ];
                  data = None;
                };
            time_created = 1950L;
            time_ran = Some 1960L;
            time_completed = None;
          };
        Text { text = "keep"; native = None };
      ]
  in
  List.iter
    (function
      | Tool t -> (
          Printf.printf "settled %s %s status=%s" t.id t.name
            (tool_state_status t.state);
          (match t.state with
           | Error e ->
               Printf.printf " err=%s/%s inputs=%d meta=%s\n" e.error.type_
                 e.error.message (List.length e.input)
                 (match e.metadata with
                  | None -> "none"
                  | Some fields -> string_of_int (List.length fields))
           | _ -> print_newline ()))
      | Text t -> Printf.printf "settled text %s\n" t.text
      | _ -> print_endline "settled other")
    unsettled;
  let loc =
    location_switched
      { directory = "/home/dev/project"; workspaceID = Some "ws_1" }
  in
  Printf.printf "loc type=%s llm=%s\n" (type_name loc)
    (Option.value (llm_user_text loc) ~default:"<none>");
  let sh =
    shell ~id:"msg_4" ~time_created:4000L ~shellID:"sh_1"
      ~output:
        {
          output = "total 0\n";
          cursor = 8;
          size = 8;
          truncated = false;
        }
      ~command:"ls -la" ~status:"exited" ()
  in
  Printf.printf "shell type=%s llm=[%s]\n" (type_name sh)
    (Option.value (llm_user_text sh) ~default:"<none>");
  let bg =
    shell ~id:"msg_5" ~time_created:5000L
      ~metadata:[ ("background", Bool true) ]
      ~shellID:"sh_2" ~command:"sleep 10" ~status:"running" ()
  in
  Printf.printf "bg llm=%s\n"
    (Option.value (llm_user_text bg) ~default:"<none>");
  let long_title = String.make 120 'x' in
  Printf.printf "title len=%d tail=%s\n"
    (String.length (truncate_title long_title))
    (String.sub (truncate_title long_title) 97 3);
  let uni_title = String.concat "" (List.init 60 (fun _ -> "\240\159\152\128")) in
  Printf.printf "uni title bytes=%d\n"
    (String.length (truncate_title uni_title));
  Printf.printf "short title=%s\n" (truncate_title "short");
  let id1 = create_id () in
  let sid = create_session_id () in
  Printf.printf "id shape prefix=%s len=%d ses prefix=%s len=%d\n"
    (String.sub id1 0 4) (String.length id1) (String.sub sid 0 4)
    (String.length sid)

(* oracle_src provider_transport.ml  *)
let default_headers_timeout_ms = 300_000

let default_chunk_timeout_ms = 900_000

let retry_after_max_ms = 15 * 60 * 1000

type timeouts = {
  total_ms : int option;
  headers_ms : int option;
  chunk_ms : int option;
}

let default_timeouts =
  {
    total_ms = None;
    headers_ms = Some default_headers_timeout_ms;
    chunk_ms = Some default_chunk_timeout_ms;
  }

(* [false] in the original disables a phase; here [None] does.
   A scalar timeout in the original is the total budget. *)

type auth =
  | No_auth
  | Bearer of string
  | Header of string * string (* header name, raw secret *)
  | Api_key of { header : string; prefix : string; key : string }

(* Auth.apiKey defaults: authorization header gets "Bearer " prefix,
   any other header gets no prefix. *)

let api_key ?header ?prefix key =
  let header = Option.value header ~default:"authorization" in
  let prefix =
    match prefix with
    | Some p -> p
    | None ->
        if String.lowercase_ascii header = "authorization" then "Bearer "
        else ""
  in
  Api_key { header; prefix; key }

let openai_auth key = api_key key

let anthropic_auth key = api_key ~header:"x-api-key" key

type request = {
  url : string;
  body : string;
  headers : (string * string) list;
  auth : auth;
  timeouts : timeouts;
  curl_path : string;
  (* Media / realtime negotiation: non-POST methods and non-JSON
     bodies (multipart form, SDP). Defaults keep the chat shape. *)
  method_ : string;
  content_type : string;
  (* http.encoding: JSON body compression (request-encoding). *)
  encoding : Ai_core.Request_encoding.t option;
}

let make_request ~url ~body ?(headers = []) ?(auth = No_auth)
    ?(timeouts = default_timeouts) ?(curl_path = "curl")
    ?(method_ = "POST") ?(content_type = "application/json") ?encoding () =
  (* Request preparation sanitizes lone surrogates everywhere but
     the model (sanitize.test.ts); the JSON body is where message
     text, tool input/output and native land. Clean bodies pass
     through byte-identical. *)
  let body =
    if content_type = "application/json" then
      let sanitized = Ai_core.sanitize_surrogates body in
      if sanitized = body then body else sanitized
    else body
  in
  {
    url;
    body;
    headers;
    auth;
    timeouts;
    curl_path;
    method_;
    content_type;
    encoding;
  }

type error = {
  message : string;
  problem : string;
  status : int option;
  code : string option;
  retry_after_ms : int option;
  retryable : bool;
  scope : string option; (* "headers" | "chunk" | "total" *)
  timeout_ms : int option;
  headers : (string * string) list;
  (* AIError.reason retention: complete body, HTTP context, cause. *)
  body : string option;
  http : Provider_error.http_context option;
  cause : string option;
  (* AIError.Network/Timeout transport annotation (schema/errors.ts):
     delivery "not-sent" | "rejected" | "ambiguous" | "accepted",
     operation "request" | "read" | "write". One-shot notRun and
     media READ_RETRY isRetryable read these. *)
  delivery : string option;
  operation : string option;
}

let make_error ~message ~problem ?status ?code ?retry_after_ms
    ?(retryable = false) ?scope ?timeout_ms ?(headers = []) ?body ?http
    ?cause ?delivery ?operation () =
  {
    message;
    problem;
    status;
    code;
    retry_after_ms;
    retryable;
    scope;
    timeout_ms;
    headers;
    body;
    http;
    cause;
    delivery;
    operation;
  }

type response_info = { status : int; headers : (string * string) list }

(* --- header helpers --- *)

let header_value name headers =
  let name = String.lowercase_ascii name in
  List.find_map
    (fun (k, v) ->
      if String.lowercase_ascii k = name then Some (String.trim v) else None)
    headers

let clamp_retry_after ms =
  int_of_float (min 9007199254740991. (max 0. (ceil ms)))

let month_of_name = function
  | "Jan" -> 0
  | "Feb" -> 1
  | "Mar" -> 2
  | "Apr" -> 3
  | "May" -> 4
  | "Jun" -> 5
  | "Jul" -> 6
  | "Aug" -> 7
  | "Sep" -> 8
  | "Oct" -> 9
  | "Nov" -> 10
  | "Dec" -> 11
  | _ -> -1

(* IMF-fixdate, the only HTTP-date form providers send. *)

let parse_http_date value =
  try
    let parts = String.split_on_char ' ' value in
    match List.filter (fun p -> p <> "") parts with
    | [ _weekday; day; month; year; time; _zone ] -> (
        match String.split_on_char ':' time with
        | [ h; m; s ] ->
            let tm =
              {
                Unix.tm_sec = int_of_string s;
                tm_min = int_of_string m;
                tm_hour = int_of_string h;
                tm_mday = int_of_string day;
                tm_mon = month_of_name month;
                tm_year = int_of_string year - 1900;
                tm_wday = 0;
                tm_yday = 0;
                tm_isdst = false;
              }
            in
            if tm.tm_mon < 0 then None
            else
              (* mktime is local time; correct by the local offset. *)
              let local, _ = Unix.mktime tm in
              let utc_tm = Unix.gmtime local in
              let as_utc, _ = Unix.mktime utc_tm in
              Some (local +. (local -. as_utc))
        | _ -> None)
    | _ -> None
  with _ -> None

let retry_after_ms ?(now = Unix.gettimeofday ()) headers =
  let of_millis raw =
    match float_of_string_opt raw with
    | Some ms when Float.is_finite ms -> Some (clamp_retry_after ms)
    | _ -> None
  in
  match header_value "retry-after-ms" headers with
  | Some raw -> (
      match of_millis raw with
      | Some _ as v -> v
      | None -> (
          match header_value "retry-after" headers with
          | None -> None
          | Some value -> (
              match float_of_string_opt value with
              | Some seconds when Float.is_finite seconds ->
                  Some (clamp_retry_after (seconds *. 1000.))
              | _ -> (
                  match parse_http_date value with
                  | Some date ->
                      Some (clamp_retry_after ((date -. now) *. 1000.))
                  | None -> None))))
  | None -> (
      match header_value "retry-after" headers with
      | None -> None
      | Some value -> (
          match float_of_string_opt value with
          | Some seconds when Float.is_finite seconds ->
              Some (clamp_retry_after (seconds *. 1000.))
          | _ -> (
              match parse_http_date value with
              | Some date -> Some (clamp_retry_after ((date -. now) *. 1000.))
              | None -> None)))

(* --- retry policy (errors.ts isRetryable + model-retry.ts) --- *)

let certificate_failure message code =
  let text =
    String.lowercase_ascii (Option.value code ~default:"" ^ " " ^ message)
  in
  List.exists
    (Provider_openai.contains_ci text)
    [
      "err_cert_";
      "err_tls_cert_";
      "self_signed";
      "self-signed";
      "self signed";
      "unable_to_verify_leaf_signature";
      "unable_to_get_issuer_cert";
      "cert_has_expired";
      "cert_not_yet_valid";
      "certificate verify failed";
      "certificate chain verification failed";
      "certificate does not match host";
      "cert_signature_failure";
      "cert_revoked";
      "hostname_mismatch";
      "unknown_ca";
    ]

(* schema/errors.ts isRetryable per reason tag: RateLimit and
   Provider (internal/unknown/incomplete-stream) default true,
   Timeout/Network true; QuotaExceeded (incl. the free-limit
   refusal), ContextOverflow, PayloadTooLarge, MediaLimit,
   InvalidReasoning, InvalidRequest, Authentication,
   ContentFilter, InvalidOutput, Unsupported and Incomplete
   default false. The x-should-retry hint overrides either way,
   except QuotaExceeded's FreeLimitGoActiveError refusal, which
   never retries. Status alone never makes a quota refusal
   retryable: a 429 FreeUsageLimitError settles immediately so
   the session error (and the Go upsell) surfaces at once. *)

let retryable_of ~problem ~status ~headers ~message ~code =
  if certificate_failure message code then false
  else if
    problem = "quota"
    && (Provider_openai.contains_ci message "FreeLimitGoActiveError"
       || (match code with
           | Some c -> Provider_openai.contains_ci c "FreeLimitGoActiveError"
           | None -> false))
  then false
  else
    (* errors.ts retryHint: only a failed response's header counts;
       a 2xx stream's x-should-retry was sent before the failure. *)
    match
      (match status with
       | Some s when s >= 400 -> header_value "x-should-retry" headers
       | _ -> None)
    with
    | Some "true" -> true
    | Some "false" -> false
    | _ -> (
        match problem with
        | "rate-limit" | "internal" | "incomplete-stream" | "unknown"
        | "network" | "timeout" ->
            true
        | _ -> false)

(* Exponential from 2s capped at 10s per gap; a provider
   retry-after (rate-limit / internal only) raises the gap, itself
   capped at 15 minutes. Original adds jitter; [jitter] scales the
   exponential part so callers/tests stay deterministic by default. *)

exception Stop_stream

(* SSE over [send_stream]: chunks feed Stream framing incrementally,
   payloads are delivered as each event completes. EOF discards a
   trailing incomplete event (Stream.finish), matching the
   original decoder, which is fed but never flushed. *)


(* Scripted host surface: chunks/info/error injected by the test main
   (mirrors the SLA RpTransportScript model). *)
type script = {
  chunks : string list;
  info : response_info option;
  error : error option;
}

let script = ref { chunks = []; info = None; error = None }

let send_sse ?include_done ?events ?terminal ?on_info request ~on_payload =
  let parser = Stream.create ?include_done ?events ?terminal () in
  let info = ref None in
  (match !script.info with
   | Some received ->
       info := Some received;
       Option.iter (fun callback -> callback received) on_info
   | None -> ());
  try
    List.iter
      (fun chunk ->
        List.iter on_payload (Stream.feed parser chunk);
        if Stream.stopped parser then raise Stop_stream)
      !script.chunks;
    match !script.error with
    | Some e -> Error e
    | None ->
        ignore (Stream.finish parser);
        Ok
          (Option.value !info
             ~default:
               { status = 200;
                 headers = [ ("content-type", "text/event-stream") ] })
  with
  | Stop_stream ->
      Ok
        (Option.value !info
           ~default:
             { status = 200;
               headers = [ ("content-type", "text/event-stream") ] })
  | Stream.Framing_error message ->
      Error
        (make_error ~message ~problem:"invalid-output" ~retryable:false
           ?http:
             (Option.map
                (fun (info : response_info) ->
                  { Provider_error.url = request.url;
                    status = info.status;
                    headers = info.headers })
                !info)
           ())

exception Provider_error of Provider_openai.error

let of_provider_error ?http (e : Provider_openai.error) =
  let e =
    match (e.http, http) with
    | None, Some (url, status, headers) ->
        Provider_openai.with_http e ~url ~status ~headers
    | _ -> e
  in
  let headers =
    match e.http with Some http -> http.headers | None -> []
  in
  make_error ~message:e.message ~problem:e.problem ?status:e.status
    ?code:e.code ?retry_after_ms:e.retry_after_ms
    ~retryable:
      (retryable_of ~problem:e.problem ~status:e.status ~headers
         ~message:e.message ~code:e.code)
    ~headers ?body:e.body ?http:e.http ?cause:e.cause ()

let stream_openai ?metadata_key ?require_finish_reason ?include_raw
    ?custom_tools request ~on_event =
  let parser =
    Provider_openai.create_parser ?metadata_key ?require_finish_reason
      ?include_raw ?custom_tools ()
  in
  let step payload =
    match Provider_openai.step parser payload with
    | Ok events -> List.iter on_event events
    | Error e ->
        raise
          (Provider_error
             (if e.body = None then { e with body = Some payload } else e))
  in
  let info = ref None in
  let http () =
    Option.map
      (fun (info : response_info) -> (request.url, info.status, info.headers))
      !info
  in
  try
    match
      (* openai-chat.ts terminal: the [DONE] sentinel. *)
      send_sse ~include_done:true ~terminal:Stream.done_terminal
        ~on_info:(fun received -> info := Some received)
        request ~on_payload:step
    with
    | Error e -> Error e
    | Ok info ->
        if parser.finished then Ok info
        else
          (match Provider_openai.finish_events parser with
           | Ok events ->
               List.iter on_event events;
               Ok info
           | Error e -> Error (of_provider_error ?http:(http ()) e))
  with Provider_error e -> Error (of_provider_error ?http:(http ()) e)

let stream_anthropic ?metadata_key ?include_raw request ~on_event =
  let parser =
    Provider_anthropic.create_parser ?metadata_key ?include_raw ()
  in
  let step payload =
    match Provider_anthropic.step parser payload with
    | Ok events -> List.iter on_event events
    | Error e ->
        raise
          (Provider_error
             (if e.body = None then { e with body = Some payload } else e))
  in
  let info = ref None in
  let on_info received = info := Some received in
  try
    (* includeRaw sees frames outside the named event set too.
       anthropic-messages defines no terminal predicate in the
       original; consume until EOF (an error frame fails in step). *)
    if Option.value include_raw ~default:false then
      send_sse ~terminal:Stream.never_terminal ~on_info request
        ~on_payload:step
    else
      send_sse ~events:Provider_anthropic.sse_events
        ~terminal:Stream.never_terminal ~on_info request ~on_payload:step
  with Provider_error e ->
    Error
      (of_provider_error
         ?http:
           (Option.map
              (fun (info : response_info) ->
                (request.url, info.status, info.headers))
              !info)
         e)

(* Whole-body collect for media / realtime negotiation: status,
   headers and body bytes (audio, SDP, JSON). *)

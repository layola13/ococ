open Ocaml_opencode_lib

(* Truncated chunked response body (user 2026-12-31 21:24 CST:
   55m turn, Error: sqrequest: truncated chunked response body).
   A stream cut mid-response is Network/read in the original
   (executor-service.ts "Connection lost while reading the
   response"), retryable for 10 step retries (model-retry.ts);
   the session error says so in plain words, never the bare
   sqrequest string alone. *)

let check name cond = if not cond then failwith ("truncchunk: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let transport_error message =
  {
    Provider_transport.message;
    problem = "network";
    status = Some 200;
    code = None;
    retry_after_ms = None;
    retryable = true;
    timeout_ms = None;
    body = None;
    headers = [];
    http = None;
    cause = None;
    delivery = Some "accepted";
    operation = Some "read";
    scope = None;
  }

let () =
  let mapped =
    Runner_provider.error_of_transport
      (transport_error
         "Connection lost while reading the response: sqrequest: \
          truncated chunked response body")
  in
  check "retryable preserved" mapped.Session_runner.retryable;
  check "type transport"
    (mapped.Session_runner.error.Message.type_ = "provider.transport");
  check "plain words cut"
    (contains mapped.Session_runner.error.Message.message
       "connection to the model was cut");
  check "plain words intact"
    (contains mapped.Session_runner.error.Message.message
       "conversation is intact");
  check "plain words retries"
    (contains mapped.Session_runner.error.Message.message
       "retries automatically");
  check "raw detail kept"
    (contains mapped.Session_runner.error.Message.message
       "truncated chunked response body");
  (* bare detail (older sqrequest / curl path) maps the same *)
  let bare =
    Runner_provider.error_of_transport
      (transport_error "sqrequest: truncated chunked response body")
  in
  check "bare retryable" bare.Session_runner.retryable;
  check "bare plain words"
    (contains bare.Session_runner.error.Message.message
       "connection to the model was cut");
  (* retry policy: proposed for the general schedule *)
  let state = Session_runner.fresh_retry_state () in
  (match Session_runner.retry_policy_decision state mapped with
   | Some decision ->
       check "policy proposes retry" decision.Session_runner.retry
   | None -> failwith "truncchunk: policy must propose a retry");
  print_endline "truncchunk ok"

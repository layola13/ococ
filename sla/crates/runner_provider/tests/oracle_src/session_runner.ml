(* oracle_src session_runner.ml  *)
type provider_error = {
  error : Message.error;
  retryable : bool;
  code : string option;
  body : string option;
  http : Provider_error.http_context option;
  raw_message : string option;
  delivery : string option;
}

let provider_error ?code ?raw_message ?(retryable = false) ?body ?http
    ?delivery error =
  { error; retryable; code; body; http; raw_message; delivery }

type request = {
  session_id : string;
  agent : Agent.info;
  model : Message.model_ref;
  step : int;
  attempt : int;
  last_step : bool;
  system : string list;
  history : Message.t list;
}

type provider = request -> (Turn.event list, provider_error) result

let unreachable_codes =
  [ "ENOTFOUND"; "EAI_AGAIN"; "ENETUNREACH"; "EHOSTUNREACH"; "ENETDOWN" ]

(* The main path spells a network failure "provider.transport"
   (to-session-error) while one-shot transport mapping keeps
   "network": one class for retry judgement. *)

let is_network_class type_ =
  type_ = "network" || type_ = "provider.transport"

let is_unreachable (error : provider_error) =
  is_network_class error.error.type_
  &&
  match error.code with
  | Some code -> List.mem code unreachable_codes
  | None -> false

let contains_ci haystack needle =
  let haystack = String.lowercase_ascii haystack
  and needle = String.lowercase_ascii needle in
  let hlen = String.length haystack and nlen = String.length needle in
  let rec go i =
    i + nlen <= hlen
    && (String.sub haystack i nlen = needle || go (i + 1))
  in
  nlen = 0 || go 0

let is_certificate_failure (error : provider_error) =
  is_network_class error.error.type_
  && List.exists
       (contains_ci
          ((Option.value error.code ~default:"") ^ " " ^ error.error.message))
       [
         "ERR_CERT_";
         "ERR_TLS_CERT_";
         "DEPTH_ZERO_SELF_SIGNED_CERT";
         "SELF_SIGNED_CERT_IN_CHAIN";
         "UNABLE_TO_VERIFY_LEAF_SIGNATURE";
         "UNABLE_TO_GET_ISSUER_CERT";
         "CERT_HAS_EXPIRED";
         "CERT_NOT_YET_VALID";
         "CERT_SIGNATURE_FAILURE";
         "CERT_REVOKED";
         "HOSTNAME_MISMATCH";
         "UNKNOWN_CA";
         "certificate verify failed";
         "certificate chain verification failed";
         "certificate does not match host";
         "self-signed certificate";
         "self signed certificate";
       ]

(* Exponential from 2s capped at 10s per gap; a provider
   retry-after raises the gap, bounded to 15 minutes.
   model-retry.ts schedule is jittered (x[0.8,1.2]) BEFORE the
   retry-after max, so retry-after stays a hard floor; the
   result is ceiled. [jitter] is injectable for tests. *)

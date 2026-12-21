(* Http_engine face used by lib/oauth_exec.ml curl_transport:
   scripted collected responses + request log byte-mirroring
   the SLA host curl_queue / curl_log. The curl_argv callback
   is invoked so the exact argv oauth_exec builds is logged. *)

type collected = {
  raw : string;
  stderr : string;
  status : Unix.process_status;
  timed_out : bool;
  too_large : bool;
  engine : string;
}

type log_entry = {
  meth : string;
  url : string;
  headers : (string * string) list;
  body : string;
  argv : string list;
}

let script : (collected, string) result list ref = ref []
let log : log_entry list ref = ref []

let reset () =
  script := [];
  log := []

let request ?curl_path:_ ?stdin_text:_ ?deadline:_ ?cap:_ ~method_
    ~url ~headers ~body ~redirects:_ ~curl_argv () =
  let argv = curl_argv () in
  log :=
    !log
    @ [
        {
          meth = method_;
          url;
          headers;
          body = Option.value body ~default:"";
          argv;
        };
      ];
  match !script with
  | item :: rest ->
      script := rest;
      item
  | [] -> Error "no scripted curl response"

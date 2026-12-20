(* Credential stub face: verbatim type value + expiring from
   lib/credential.ml (the only Credential surface
   lib/mcp_remote.ml touches). *)

type metadata = (string * Json.t) list

type value =
  | Key of { key : string; metadata : metadata option }
  | OAuth of {
      method_id : string;
      refresh : string;
      access : string;
      expires : int;
      metadata : metadata option;
    }
  | External of { method_id : string; metadata : metadata option }

let expiring ?(margin_ms = 5 * 60 * 1000) ~now_ms = function
  | OAuth { expires; _ } -> expires <> 0 && expires <= now_ms + margin_ms
  | Key _ | External _ -> false


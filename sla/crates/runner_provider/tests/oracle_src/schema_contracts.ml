(* oracle_src schema_contracts.ml  *)
let field name json = Json.find name json

let string_field name json =
  match field name json with Some (Json.String s) -> Some s | _ -> None

let has_non_space s =
  let rec go i =
    i < String.length s
    && (match s.[i] with ' ' | '\t' | '\n' | '\r' -> go (i + 1) | _ -> true)
  in
  go 0

(* --- agent.ts Agent.Color: arbitrary string at the public boundary.
   (Config agent colors are the hex-restricted schema in
   config/agent.ts; see Config.valid_color.) --- *)

type go_action = { kind : string; url : string }

type go_refusal = {
  workspace : string option;
  reason : string option;
  resumes_at_ms : float option;
  limit_name : string option;
  product : string option;
  source : string option;
  action : go_action option;
  secondary : go_action option;
}

let go_action_kinds =
  [ "renew"; "pay"; "update_payment"; "resume"; "extra_usage"; "upgrade"; "add_balance" ]

let go_console_action json =
  match (string_field "kind" json, string_field "url" json) with
  | Some kind, Some url when List.mem kind go_action_kinds ->
      let prefix = "https://" in
      if
        String.length url > String.length prefix
        && String.sub url 0 (String.length prefix) = prefix
      then
        let rest =
          String.sub url (String.length prefix)
            (String.length url - String.length prefix)
        in
        let authority =
          match String.index_opt rest '/' with
          | Some i -> String.sub rest 0 i
          | None -> rest
        in
        if
          (not (String.contains authority '@'))
          && (authority = "opencode.ai"
              || (String.length authority > 12
                  && String.sub authority (String.length authority - 12) 12
                     = ".opencode.ai"))
        then Some { kind; url }
        else None
      else None
  | _ -> None

let go_workspace_valid workspace =
  let check prefix =
    String.length workspace > String.length prefix
    && String.sub workspace 0 (String.length prefix) = prefix
    &&
    let rec go i =
      i >= String.length workspace
      ||
      (match workspace.[i] with
       | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '-' -> go (i + 1)
       | _ -> false)
    in
    go (String.length prefix)
  in
  check "org_" || check "wrk_"

(* ISO-8601 UTC instant to epoch ms (Date.parse for the shapes the
   gateway sends, e.g. 2027-01-10T00:00:00.000Z). *)

let parse_iso_ms s =
  try
    if String.length s < 20 then None
    else
      let num start len = int_of_string (String.sub s start len) in
      let year = num 0 4 and month = num 5 2 and day = num 8 2 in
      let hour = num 11 2 and minute = num 14 2 and second = num 17 2 in
      if
        s.[4] <> '-' || s.[7] <> '-' || s.[10] <> 'T' || s.[13] <> ':'
        || s.[16] <> ':'
      then None
      else
        let millis =
          if String.length s > 20 && s.[19] = '.' then
            let digits = ref "" in
            let i = ref 20 in
            while
              !i < String.length s && s.[!i] >= '0' && s.[!i] <= '9'
            do
              digits := !digits ^ String.make 1 s.[!i];
              incr i
            done;
            let d = !digits in
            if d = "" then 0
            else
              int_of_string
                (String.sub (d ^ "000") 0 3)
          else 0
        in
        (* days from civil (Howard Hinnant's algorithm) *)
        let y = if month <= 2 then year - 1 else year in
        let era = (if y >= 0 then y else y - 399) / 400 in
        let yoe = y - (era * 400) in
        let mp = (month + 9) mod 12 in
        let doy = ((153 * mp) + 2) / 5 + day - 1 in
        let doe = (yoe * 365) + (yoe / 4) - (yoe / 100) + doy in
        let days = (era * 146097) + doe - 719468 in
        Some
          (float_of_int
             ((((days * 24 + hour) * 60 + minute) * 60 + second) * 1000
             + millis))
  with _ -> None

let go_refusal_decode body =
  match body with
  | None -> None
  | Some body -> (
      match Json.parse body with
      | Error _ -> None
      | Ok json -> (
          match field "metadata" json with
          | Some (Json.Object _ as metadata) ->
              let lenient_string name = string_field name metadata in
              let reason =
                match lenient_string "reason" with
                | Some r
                  when List.mem r
                         [ "none"; "upcoming"; "lapsed"; "paused"; "ended" ] ->
                    Some r
                | _ -> None
              in
              let source =
                match lenient_string "source" with
                | Some s when List.mem s [ "go_balance"; "balance" ] -> Some s
                | _ -> None
              in
              Some
                {
                  workspace =
                    (match lenient_string "workspace" with
                     | Some w when go_workspace_valid w -> Some w
                     | _ -> None);
                  reason;
                  resumes_at_ms =
                    Option.bind (lenient_string "resumesAt") parse_iso_ms;
                  limit_name = lenient_string "limitName";
                  product = lenient_string "product";
                  source;
                  action =
                    Option.bind (field "action" metadata) go_console_action;
                  secondary =
                    Option.bind (field "secondary" metadata) go_console_action;
                }
          | _ -> None))

let go_plan_name = function
  | Some "go-teams" -> "Go Teams"
  | Some "go-plus" -> "Go Plus"
  | _ -> "Go"

let go_page = function
  | Some workspace -> "https://opencode.ai/console/" ^ workspace ^ "/go"
  | None -> "https://opencode.ai/console/go"

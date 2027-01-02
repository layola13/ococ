(* Substitute stub for lib/acp.ml, slice24.
   Extracted subset: terminal + stop_reason verbatim
   (758-767). Harness additions: call log + raise switch. *)
type terminal = Succeeded | Interrupted | Failed

let raise_stop : string option ref = ref None

let stop_reason ~terminal ?finish ?error () =
  Message.log_add
    (Printf.sprintf "acp_stop_reason terminal=%s finish=%s error=%s"
       (match terminal with
       | Succeeded -> "succeeded"
       | Interrupted -> "interrupted"
       | Failed -> "failed")
       (Option.value finish ~default:"-")
       (Option.value error ~default:"-"));
  (match !raise_stop with Some m -> failwith m | None -> ());
  if terminal = Interrupted || error = Some "aborted" then "cancelled"
  else if finish = Some "length" then "max_tokens"
  else if finish = Some "content-filter"
          || error = Some "provider.content-filter"
  then "refusal"
  else "end_turn"
